/// A tenant's keys wrapped a second time by its own key-encryption key,
/// through `TomTenantKeys` and the tenant table that records the key's
/// reference — against MariaDB or PostgreSQL. The key service is a key the
/// test controls; the provider packages' KMS keys are exercised against
/// their emulators in `tom_core_secrets_providers`.
@Tags(['db'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/test_database.dart';

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

const String _kekTable = 'tom_tenant_key_encryption_key';
const String _materialTable = 'tom_tenant_key_material';

/// A tenant's key in a key service the test controls.
class _TenantKey implements TomKeyEncryptionKey {
  _TenantKey(this.id, int seed)
    : _key = TomAesKeyEncryptionKey(id, List.filled(32, seed));

  @override
  final String id;
  final TomAesKeyEncryptionKey _key;
  bool revoked = false;

  void _call() {
    if (revoked) {
      throw TomSecretsException(
        'secrets.kek.failed',
        'KMS refused: 400 DisabledException',
        parameters: {'status': 400},
      );
    }
  }

  @override
  Future<List<int>> wrap(List<int> dataKey, {required String keyId}) async {
    _call();
    return _key.wrap(dataKey, keyId: keyId);
  }

  @override
  Future<List<int>> unwrap(List<int> wrapped, {required String keyId}) async {
    _call();
    return _key.unwrap(wrapped, keyId: keyId);
  }
}

void main() async {
  final reachable = await TestDatabase.isReachable();
  final String? skipReason = reachable
      ? null
      : 'No ${TestDatabase.engine} server reachable on '
            '${TestDatabase.host}:${TestDatabase.port} — start one with '
            'testkit :test --profile db or --profile db-postgres';

  group('TomTenantKeys with a tenant key-encryption key (DB-backed)', () {
    late TomDataSourceInfo base;
    late TomTenancy tenancy;
    late Directory root;
    late TomTenantKeys keys;
    late TomTenantKeyEncryption encryption;
    final serviceKeys = {
      'acme-kms': _TenantKey('acme-kms', 1),
      'acme-kms-2': _TenantKey('acme-kms-2', 2),
      'globex-kms': _TenantKey('globex-kms', 3),
    };
    var now = DateTime.utc(2026, 12, 21, 12);
    final reports = <TomTenantKekUnavailable>[];
    final database = TestDatabase.databaseName;
    final schemas = ['${database}_bkglobex', '${database}_bkacme'];

    TomSqlDatasource main() =>
        TomDataSourceInfo.getDataSourceInfo('main')!.datasource
            as TomSqlDatasource;

    Future<T> inTenant<T>(String tenant, Future<T> Function() body) =>
        tenancy.runFor(tenant, body);

    /// The stored `material` values of [tenant], past every scope and the
    /// decryption.
    Future<List<String>> storedMaterial(String tenant) =>
        tenancy.runFor(tenant, () async {
          final datasource =
              TomDataSourceInfo.route(
                    TomDataSourceInfo.getBaseDataSourceInfo('main')!,
                  ).datasource
                  as TomSqlDatasource;
          final result = await datasource.executeResult(
            'SELECT material FROM $_materialTable WHERE tenant_id = :tenant',
            {'tenant': tenant},
          );
          return [for (final row in result.rows) row.text('material')!];
        });

    TomTenantKekReference reference(String id) => TomTenantKekReference(
      kind: 'test-kms',
      id: id,
      settings: {'keyName': id},
    );

    /// The private keys of [tenant] as stored, past the field keyring: what
    /// the field encryption decrypts to.
    Future<List<String>> storedPrivateKeys(String tenant) => inTenant(
      tenant,
      () async => [
        for (final row in await TomTenantSigningKeyRepository().findAll())
          row.privateKeyJson,
      ],
    );

    Future<String> signedBy(String tenant) => inTenant(tenant, () async {
      final key = await keys.signingKey();
      return jwt
          .JWT({'sub': 'alice'}, header: {'kid': key.publicKey.keyId})
          .sign(key.signingKey, algorithm: key.publicKey.algorithm.algorithm);
    });

    setUpAll(() async {
      if (!reachable) return;
      initializeReflection();
      base = await TestDatabase.register();
      for (final schema in schemas) {
        await TestDatabase.dropSchema(base.datasource, schema);
      }
      await TomDataSourceInfo.initializeDatasourceInfo(<String, dynamic>{
        'main': TestDatabase.datasourceConfig[TestDatabase.datasourceName],
      });
      final dialect = (base.datasource as TomSqlDatasource).sqlDialect;
      root = Directory.systemTemp.createTempSync('tom_tenant_kek_');
      File(p.join(root.path, 'tenant', 'default', 'main', '[1]-keys.sql'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '-- tom:expand\n'
          '${dialect.translateCanonicalScript(TomTenantSigningKey.createTableSql)};\n'
          '${dialect.translateCanonicalScript(TomTenantKekRow.createTableSql)};\n'
          '${dialect.translateCanonicalScript(TomTenantKekMaterialRow.createTableSql)};',
        );
      await TomFieldEncryption.install(
        TomFieldKeyring(
          store: TomMemoryDataKeyStore(),
          keys: [TomAesKeyEncryptionKey('kek-1', List.filled(32, 9))],
        ),
      );
      final compromised = TomSqlCompromisedKeys(base.datasource);
      await base.datasource.executeCommand(
        'DROP TABLE IF EXISTS $defaultCompromisedKeyTable',
      );
      tenancy = TomTenancy(
        types: [
          TomTenantType(
            'default',
            migrations: p.join(root.path, 'tenant', 'default'),
          ),
        ],
        tenants: [
          TomTenant('bkacme'),
          TomTenant('bkglobex', isolation: TomTenantIsolation.schema),
        ],
        datasources: {'main'},
        createSchemas: true,
        registry: TomMemoryTenantRegistry(),
      );
      await TomTenancy.install(tenancy);
      for (final tenant in ['bkacme', 'bkglobex']) {
        await tenancy.migrateTenant(tenant);
      }
      TomKeyEncryptionKeyKinds.register('test-db-hsm', (id, settings) async {
        final pin =
            settings[TomKeyEncryptionKeyKinds.credentialSetting]
                as TomProtectedValue?;
        return pin?.reveal() == '4711'
            ? serviceKeys[id]!
            : throw TomSecretsException(
                'secrets.kek.failed',
                'CKR_PIN_INCORRECT',
                parameters: {'status': 401},
              );
      }, takesCredential: true);
      encryption = TomTenantKeyEncryption(
        store: TomSqlTenantKekStore(),
        materials: TomSqlTenantKekMaterialStore(),
        keyFor: (reference) async => reference.kind == 'test-db-hsm'
            ? TomKeyEncryptionKeyKinds.factoryFor(reference.kind)!(
                reference.id,
                {
                  TomKeyEncryptionKeyKinds.credentialSetting:
                      ?reference.credential,
                },
              )
            : serviceKeys[reference.id]!,
        clock: () => now,
      );
      encryption.onUnavailable(reports.add);
      keys = TomTenantKeys(
        TomTenantSigningKeyRepository(),
        compromised: compromised,
        tenantEncryption: encryption,
      );
      addTearDown(() async {
        TomFieldEncryption.reset();
        await TomTenancy.reset();
        for (final schema in schemas) {
          await TestDatabase.dropSchema(base.datasource, schema);
        }
        root.deleteSync(recursive: true);
      });
    });

    tearDownAll(() async {
      if (reachable) await TestDatabase.reset();
    });

    test('BK-1: a tenant\'s existing keys are sealed when it brings its own '
        'key, and new ones from then on; it signs while the key is '
        'reachable', () async {
      await inTenant('bkacme', () => keys.generateTenantKey(activate: true));
      expect(
        (await storedPrivateKeys('bkacme')).single,
        startsWith('{'),
        reason: 'wrapped by the installation alone so far',
      );
      await inTenant(
        'bkacme',
        () => keys.useTenantKeyEncryption(reference('acme-kms')),
      );
      await inTenant('bkacme', () => keys.generateTenantKey());
      final stored = await storedPrivateKeys('bkacme');
      expect(stored, hasLength(2));
      expect(
        stored,
        everyElement(startsWith(TomTenantKeyEncryption.sealedPrefix)),
      );
      expect(stored.join(), isNot(contains('"d"')));
      final token = await signedBy('bkacme');
      final kid = jwt.JWT.decode(token).header!['kid'] as String;
      final key = await inTenant('bkacme', () => keys.verificationKey(kid));
      jwt.JWT.verify(token, key.verificationKey);
      expect(
        await inTenant('bkacme', () => keys.keyPairs()),
        hasLength(2),
        reason: 'the private halves open',
      );
    });

    test('BK-2: the reference lives in the tenant\'s own place and carries no '
        'credential', () async {
      await inTenant(
        'bkglobex',
        () => keys.useTenantKeyEncryption(reference('globex-kms')),
      );
      expect(
        await TomTenantTables.count(main(), _kekTable, 'tenant_id', 'bkglobex'),
        0,
        reason: 'a schema tenant\'s record is in its own schema',
      );
      expect(
        await TomTenantTables.count(main(), _kekTable, 'tenant_id', 'bkacme'),
        1,
      );
      final check = await encryption.check('bkglobex');
      expect(check.status, TomTenantKekStatus.available);
      expect(check.reference!.settings, {'keyName': 'globex-kms'});
    });

    test('BK-3: once the key is revoked, the tenant stops signing within the '
        'cache time and it is reported; verifying goes on', () async {
      final token = await signedBy('bkacme');
      serviceKeys['acme-kms']!.revoked = true;
      // Still within the cache time: the cached key serves.
      await signedBy('bkacme');
      now = now.add(encryption.cacheTime);
      await expectLater(signedBy('bkacme'), _throwsKey('tenant_kek.revoked'));
      expect(reports.last.tenant, 'bkacme');
      expect(reports.last.status, TomTenantKekStatus.revoked);
      expect(
        (await encryption.check('bkacme')).status,
        TomTenantKekStatus.revoked,
      );
      final kid = jwt.JWT.decode(token).header!['kid'] as String;
      final key = await inTenant('bkacme', () => keys.verificationKey(kid));
      jwt.JWT.verify(token, key.verificationKey);

      serviceKeys['acme-kms']!.revoked = false;
      await signedBy('bkacme');
    });

    test('BK-4: a rotation to a new key re-wraps; the old key is no longer '
        'needed', () async {
      await encryption.rewrap('bkacme', to: reference('acme-kms-2'));
      serviceKeys['acme-kms']!.revoked = true;
      encryption.forget();
      await signedBy('bkacme');
      expect((await encryption.check('bkacme')).reference!.id, 'acme-kms-2');
      serviceKeys['acme-kms']!.revoked = false;
    });

    test('BK-5: a backup carries the record; a restore keeps the current one '
        'and the keys it seals', () async {
      final backup = await tenancy.exportTenant('bkacme');
      expect(backup.tables.map((t) => t.table), contains(_kekTable));
      await encryption.rewrap('bkacme', to: reference('acme-kms'));
      expect(await tenancy.importTenant(backup, replace: true), isEmpty);
      expect(
        (await encryption.check('bkacme')).reference!.id,
        'acme-kms',
        reason: 'the restore kept the current record',
      );
      encryption.forget();
      await signedBy('bkacme');
    });

    test('BK-6: a tenant can stop: its keys are wrapped by the installation '
        'alone again', () async {
      await inTenant('bkglobex', () => keys.generateTenantKey(activate: true));
      await inTenant('bkglobex', () => keys.stopTenantKeyEncryption());
      expect(
        await storedPrivateKeys('bkglobex'),
        everyElement(startsWith('{')),
      );
      expect(await encryption.isEnabled('bkglobex'), isFalse);
      serviceKeys['globex-kms']!.revoked = true;
      encryption.forget();
      await signedBy('bkglobex');
      serviceKeys['globex-kms']!.revoked = false;
    });

    test('BK-7: while the tenant\'s key is revoked the emergency key stands '
        'in: new keys of every use sign at once, the unreadable ones are '
        'withdrawn; once the own key answers for the stability period the '
        'tenant goes back to it', () async {
      final before = await signedBy('bkacme');
      final oldKid = jwt.JWT.decode(before).header!['kid'] as String;
      serviceKeys['acme-kms']!.revoked = true;
      encryption.forget();
      await expectLater(signedBy('bkacme'), _throwsKey('tenant_kek.revoked'));

      final emergency = await inTenant(
        'bkacme',
        () => keys.useTemporaryKey(setBy: 'admin-1'),
      );
      expect(emergency.newKeys.map((k) => k.purpose), [
        TomTenantKeyPurpose.tokenSigning,
      ]);
      final token = await signedBy('bkacme');
      final kid = jwt.JWT.decode(token).header!['kid'] as String;
      expect(kid, emergency.newKeys.single.keyId);
      jwt.JWT.verify(
        token,
        (await inTenant(
          'bkacme',
          () => keys.verificationKey(kid),
        )).verificationKey,
      );
      await expectLater(
        inTenant('bkacme', () => keys.verificationKey(oldKid)),
        throwsA(isA<TomTenantKeyException>()),
        reason: 'the unreadable key is withdrawn, no overlap',
      );
      final stored = await storedMaterial('bkacme');
      expect(stored, hasLength(1));
      final kept = await TomSqlTenantKekMaterialStore().read(
        'bkacme',
        TomTenantKekMaterialKind.temporaryKey,
      );
      expect(kept!.fingerprint, emergency.fingerprint);
      expect(kept.setBy, 'admin-1');
      expect(
        stored.single,
        isNot(contains(kept.value.withRevealed(base64.encode))),
        reason: 'only ciphertext of the field keyring is stored',
      );

      const stability = Duration(hours: 1);
      expect(
        await encryption.tryReturn('bkacme', stability: stability),
        TomTenantKekReturn.ownKeyFailing,
      );
      serviceKeys['acme-kms']!.revoked = false;
      expect(
        await encryption.tryReturn('bkacme', stability: stability),
        TomTenantKekReturn.waiting,
      );
      now = now.add(stability);
      expect(
        await encryption.tryReturn('bkacme', stability: stability),
        TomTenantKekReturn.returned,
      );
      expect(await storedMaterial('bkacme'), isEmpty);
      expect((await encryption.check('bkacme')).isTemporary, isFalse);
      encryption.forget();
      expect(await signedBy('bkacme'), isNotEmpty);
      serviceKeys['acme-kms']!.revoked = true;
      encryption.forget();
      await expectLater(
        signedBy('bkacme'),
        _throwsKey('tenant_kek.revoked'),
        reason: 'the keys made under the emergency key are now the own key\'s',
      );
      serviceKeys['acme-kms']!.revoked = false;
    });

    test('BK-8: an HSM key reached with a credential kept in the tenant\'s '
        'data source, as ciphertext only: the tenant signs, and stops when '
        'the credential no longer opens the key', () async {
      final hsm = TomTenantKekReference(
        kind: 'test-db-hsm',
        id: 'globex-kms',
        settings: {'tokenLabel': 'globex', 'keyLabel': 'kek'},
      );
      await inTenant(
        'bkglobex',
        () => keys.useTenantKeyEncryption(
          hsm,
          credential: TomProtectedValue.fromBytes(
            Uint8List.fromList(utf8.encode('4711')),
          ),
        ),
      );
      final stored = await storedMaterial('bkglobex');
      expect(stored, hasLength(1));
      expect(
        stored.single,
        isNot(contains(base64.encode(utf8.encode('4711')))),
      );
      expect(
        await TomTenantTables.count(
          main(),
          _materialTable,
          'tenant_id',
          'bkglobex',
        ),
        0,
        reason: 'a schema tenant\'s credential is in its own schema',
      );
      encryption.forget();
      await signedBy('bkglobex');
      serviceKeys['globex-kms']!.revoked = true;
      encryption.forget();
      await expectLater(signedBy('bkglobex'), _throwsKey('tenant_kek.revoked'));
      serviceKeys['globex-kms']!.revoked = false;
    });
  }, skip: skipReason);
}
