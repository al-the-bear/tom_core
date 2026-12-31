/// A tenant's own keys in its own data source: placement, rotation, the
/// compromised list, a key-encryption-key change, backup, restore, move and
/// deletion — against MariaDB or PostgreSQL.
@Tags(['db'])
library;

import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/test_database.dart';

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

const String _table = 'tom_tenant_signing_key';

void main() async {
  final reachable = await TestDatabase.isReachable();
  final String? skipReason = reachable
      ? null
      : 'No ${TestDatabase.engine} server reachable on '
            '${TestDatabase.host}:${TestDatabase.port} — start one with '
            'testkit :test --profile db or --profile db-postgres';

  group('TomTenantKeys (DB-backed)', () {
    late TomDataSourceInfo base;
    late TomTenancy tenancy;
    late Directory root;
    late TomSqlCompromisedKeys compromised;
    late TomTenantKeys keys;
    final dataKeys = TomMemoryDataKeyStore();
    final kek1 = TomAesKeyEncryptionKey('kek-1', List.filled(32, 1));
    final kek2 = TomAesKeyEncryptionKey('kek-2', List.filled(32, 2));
    final database = TestDatabase.databaseName;
    final schemas = ['${database}_tkglobex', '${database}_tkacme'];

    TomSqlDatasource main() =>
        TomDataSourceInfo.getDataSourceInfo('main')!.datasource
            as TomSqlDatasource;

    /// The rows of [tenant] in the shared schema — read with raw SQL.
    Future<int> sharedRows(String tenant) =>
        TomTenantTables.count(main(), _table, 'tenant_id', tenant);

    /// The stored `private_key` values of the tenant in context, past every
    /// scope and the decryption.
    Future<List<String>> storedPrivateKeys(String tenant) =>
        tenancy.runFor(tenant, () async {
          final datasource =
              TomDataSourceInfo.route(
                    TomDataSourceInfo.getBaseDataSourceInfo('main')!,
                  ).datasource
                  as TomSqlDatasource;
          final result = await datasource.executeResult(
            'SELECT private_key FROM $_table WHERE tenant_id = :tenant',
            {'tenant': tenant},
          );
          return [for (final row in result.rows) row.text('private_key')!];
        });

    Future<T> inTenant<T>(String tenant, Future<T> Function() body) =>
        tenancy.runFor(tenant, body);

    Future<String> signedBy(String tenant) => inTenant(tenant, () async {
      final key = await keys.signingKey();
      return jwt
          .JWT({'sub': 'alice'}, header: {'kid': key.publicKey.keyId})
          .sign(key.signingKey, algorithm: key.publicKey.algorithm.algorithm);
    });

    Future<void> verifies(String tenant, String token) =>
        inTenant(tenant, () async {
          final kid = jwt.JWT.decode(token).header!['kid'] as String;
          final key = await keys.verificationKey(kid);
          jwt.JWT.verify(token, key.verificationKey);
        });

    setUpAll(() async {
      if (!reachable) return;
      initializeReflection();
      base = await TestDatabase.register();
      for (final schema in schemas) {
        await TestDatabase.dropSchema(base.datasource, schema);
      }
      // The entity declares `datasource: 'main'`, a data source of its own so
      // tenancy routes it like any other.
      await TomDataSourceInfo.initializeDatasourceInfo(<String, dynamic>{
        'main': TestDatabase.datasourceConfig[TestDatabase.datasourceName],
      });
      root = Directory.systemTemp.createTempSync('tom_tenant_keys_');
      File(p.join(root.path, 'tenant', 'default', 'main', '[1]-keys.sql'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '-- tom:expand\n'
          '${main().sqlDialect.translateCanonicalScript(TomTenantSigningKey.createTableSql)};',
        );
      await TomFieldEncryption.install(
        TomFieldKeyring(store: dataKeys, keys: [kek1]),
      );
      compromised = TomSqlCompromisedKeys(base.datasource);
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
          TomTenant('tkacme'),
          TomTenant('tkglobex', isolation: TomTenantIsolation.schema),
          TomTenant('tkumbrella'),
        ],
        datasources: {'main'},
        createSchemas: true,
        registry: TomMemoryTenantRegistry(),
      );
      await TomTenancy.install(tenancy);
      for (final tenant in ['tkacme', 'tkglobex', 'tkumbrella']) {
        await tenancy.migrateTenant(tenant);
      }
      keys = TomTenantKeys(
        TomTenantSigningKeyRepository(),
        compromised: compromised,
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

    test('TK-1: a shared tenant\'s key lives under its tenant id, its private '
        'half encrypted, and signs what it verifies', () async {
      await expectLater(
        inTenant('tkacme', () => keys.signingKey()),
        _throwsKey('tenant_keys.no_active_key'),
        reason: 'a tenant without a key cannot sign',
      );
      final info = await inTenant(
        'tkacme',
        () => keys.generateTenantKey(activate: true),
      );
      expect(info.state, TomTenantKeyState.active);
      expect(info.algorithm, TomJwtAlgorithm.rs256, reason: 'the default');
      expect(await sharedRows('tkacme'), 1);
      final stored = (await storedPrivateKeys('tkacme')).single;
      expect(TomFieldEncryption.isCiphertext(stored), isTrue);
      expect(stored, isNot(contains('"d"')));
      final token = await signedBy('tkacme');
      await verifies('tkacme', token);
      expect((await inTenant('tkacme', keys.checkTenantKey)).ok, isTrue);
    });

    test('TK-2: a schema tenant\'s key lives in its own schema, and no tenant '
        'reaches another\'s key', () async {
      final info = await inTenant(
        'tkglobex',
        () => keys.generateTenantKey(
          algorithm: TomJwtAlgorithm.es256,
          activate: true,
        ),
      );
      expect(await sharedRows('tkglobex'), 0, reason: 'not in the shared');
      expect(await storedPrivateKeys('tkglobex'), hasLength(1));
      await verifies('tkglobex', await signedBy('tkglobex'));
      await expectLater(
        inTenant('tkacme', () => keys.verificationKey(info.keyId)),
        _throwsKey('tenant_keys.unknown_key'),
      );
    });

    test('TK-3: a rotation promotes the next key; the retired one still '
        'verifies within its window', () async {
      final acmeToken = await signedBy('tkacme');
      final before = await inTenant('tkacme', keys.checkTenantKey);
      final next = await inTenant(
        'tkacme',
        () => keys.generateTenantKey(algorithm: TomJwtAlgorithm.eddsa),
      );
      expect(next.state, TomTenantKeyState.next);
      final rotated = await inTenant('tkacme', () => keys.rotateTenantKey());
      expect(rotated.keyId, next.keyId);
      final check = await inTenant('tkacme', keys.checkTenantKey);
      expect(check.active!.keyId, next.keyId);
      expect(check.next, isNull);
      expect(check.retired.single.keyId, before.active!.keyId);
      expect(check.retired.single.notAfter, isNotNull);
      await verifies('tkacme', acmeToken);
      await verifies('tkacme', await signedBy('tkacme'));
      expect(await inTenant('tkacme', keys.verificationKeys), hasLength(2));
    });

    test('TK-4: a key on the platform\'s compromised list is refused for '
        'signing and verifying, and leaves the published keys', () async {
      final token = await signedBy('tkacme');
      final active = (await inTenant('tkacme', keys.checkTenantKey)).active!;
      await compromised.mark(active.keyId, reason: 'leaked');
      await expectLater(
        inTenant('tkacme', () => keys.signingKey()),
        _throwsKey('tenant_keys.compromised'),
      );
      await expectLater(
        verifies('tkacme', token),
        _throwsKey('tenant_keys.compromised'),
      );
      expect([
        for (final key in await inTenant('tkacme', keys.verificationKeys))
          key.keyId,
      ], isNot(contains(active.keyId)));
      expect((await inTenant('tkacme', keys.checkTenantKey)).problems, [
        'activeCompromised',
      ]);
      await inTenant('tkacme', () => keys.rotateTenantKey());
      await verifies('tkacme', await signedBy('tkacme'));
    });

    test('TK-5: a key-encryption-key change re-wraps every tenant key '
        'through the re-encryption job', () async {
      final kidOf = {
        for (final tenant in ['tkacme', 'tkglobex'])
          tenant: (await inTenant(tenant, keys.checkTenantKey)).active!.keyId,
      };
      // The new key-encryption key first, the old one beside it.
      await TomFieldEncryption.install(
        TomFieldKeyring(store: dataKeys, keys: [kek2, kek1]),
      );
      for (final tenant in ['tkacme', 'tkglobex']) {
        final rotated = await inTenant(
          tenant,
          () => TomFieldEncryption.keyring!.rotateDataKey(),
        );
        final report = await inTenant(
          tenant,
          () => TomFieldReencryption(entities: [TomTenantSigningKey]).run(),
        );
        expect(report.rewritten, greaterThan(0), reason: tenant);
        for (final stored in await storedPrivateKeys(tenant)) {
          expect(TomFieldEncryption.keyIdOf(stored), rotated, reason: tenant);
        }
        await inTenant(tenant, () => TomFieldEncryption.keyring!.rewrap());
      }
      // The old key-encryption key is gone; every key still signs.
      await TomFieldEncryption.install(
        TomFieldKeyring(store: dataKeys, keys: [kek2]),
      );
      for (final tenant in ['tkacme', 'tkglobex']) {
        final key = await inTenant(tenant, () => keys.signingKey());
        expect(key.publicKey.keyId, kidOf[tenant]);
      }
    });

    test('TK-6: a backup carries the keys still encrypted; a restore over the '
        'tenant keeps its current keys, an import into an empty placement '
        'brings them back', () async {
      final backup = await tenancy.exportTenant('tkacme');
      final saved = (await inTenant('tkacme', keys.checkTenantKey)).active!;
      final backedUp = backup.tables.singleWhere((t) => t.table == _table);
      expect(backedUp.rows, hasLength(await sharedRows('tkacme')));
      expect([
        for (final row in backedUp.rows)
          row[backedUp.columns.indexWhere((c) => c.name == 'private_key')]!,
      ], everyElement(predicate(TomFieldEncryption.isCiphertext)));

      final current = await inTenant('tkacme', () => keys.rotateTenantKey());
      expect(await tenancy.importTenant(backup, replace: true), isEmpty);
      expect(
        (await inTenant('tkacme', keys.checkTenantKey)).active!.keyId,
        current.keyId,
        reason: 'the restore kept the key set',
      );
      expect(current.keyId, isNot(saved.keyId));

      await main().executeCommand(
        'DELETE FROM $_table WHERE tenant_id = :tenant',
        {'tenant': 'tkacme'},
      );
      await tenancy.importTenant(backup);
      expect(
        (await inTenant('tkacme', keys.checkTenantKey)).active!.keyId,
        saved.keyId,
      );
      await verifies('tkacme', await signedBy('tkacme'));
    });

    test('TK-7: a move carries the keys, still encrypted, into the tenant\'s '
        'new placement', () async {
      final before = await inTenant('tkacme', keys.checkTenantKey);
      final stored = await storedPrivateKeys('tkacme');
      await tenancy.moveTenant('tkacme', isolation: TomTenantIsolation.schema);
      expect(await sharedRows('tkacme'), 0, reason: 'gone from the shared');
      expect(await storedPrivateKeys('tkacme'), unorderedEquals(stored));
      final after = await inTenant('tkacme', keys.checkTenantKey);
      expect(after.active!.keyId, before.active!.keyId);
      await verifies('tkacme', await signedBy('tkacme'));
    });

    test('TK-8: the keys go with the tenant\'s deletion', () async {
      await inTenant(
        'tkumbrella',
        () => keys.generateTenantKey(activate: true),
      );
      expect(await sharedRows('tkumbrella'), 1);
      await tenancy.removeTenant('tkumbrella');
      await tenancy.purgeTenant('tkumbrella', force: true);
      expect(await sharedRows('tkumbrella'), 0);
    });

    test('TK-9: the compromised list is the platform\'s, shared by every '
        'store over the system data source', () async {
      final other = TomSqlCompromisedKeys(base.datasource);
      await compromised.mark('kid-x', reason: 'reported');
      expect(await other.isCompromised('kid-x'), isTrue);
      expect(await other.all(), contains('kid-x'));
    });
  }, skip: skipReason);
}
