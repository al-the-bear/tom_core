/// The shared one-time protocol state against MariaDB or PostgreSQL: codes,
/// pushed-request URIs and once-ids taken once across two nodes, expiring
/// after their lifetime plus the skew, each tenant's in its own placement,
/// and left out of a tenant's backup and restore.
@Tags(['db'])
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/test_database.dart';

void main() async {
  final reachable = await TestDatabase.isReachable();
  final String? skipReason = reachable
      ? null
      : 'No ${TestDatabase.engine} server reachable on '
            '${TestDatabase.host}:${TestDatabase.port} — start one with '
            'testkit :test --profile db or --profile db-postgres';

  group('TomSqlProtocolStateStore (DB-backed)', () {
    late TomDataSourceInfo base;
    late TomTenancy tenancy;
    late Directory root;
    var now = DateTime.utc(2027, 1, 1, 12);
    final database = TestDatabase.databaseName;
    final schemas = ['${database}_psglobex'];
    const code = TomProtocolStateKind.authorizationCode;
    const minute = Duration(minutes: 1);

    /// A node: a store of its own over the registered data source.
    TomSqlProtocolStateStore node() => TomSqlProtocolStateStore(
      'main',
      skew: const Duration(seconds: 30),
      clock: () => now,
    );

    Future<T> inTenant<T>(String tenant, Future<T> Function() body) =>
        tenancy.runFor(tenant, body);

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
      await base.datasource.executeCommand(
        'DROP TABLE IF EXISTS $defaultProtocolStateTable',
      );
      root = Directory.systemTemp.createTempSync('tom_protocol_state_');
      File(p.join(root.path, 'tenant', 'default', 'main', '[1]-state.sql'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '-- tom:expand\n'
          '${dialect.translateCanonicalScript(protocolStateTable(defaultProtocolStateTable).createTableDdl)};',
        );
      tenancy = TomTenancy(
        types: [
          TomTenantType(
            'default',
            migrations: p.join(root.path, 'tenant', 'default'),
          ),
        ],
        tenants: [
          TomTenant('psacme'),
          TomTenant('psglobex', isolation: TomTenantIsolation.schema),
        ],
        datasources: {'main'},
        createSchemas: true,
        registry: TomMemoryTenantRegistry(),
      );
      await TomTenancy.install(tenancy);
      for (final tenant in ['psacme', 'psglobex']) {
        await tenancy.migrateTenant(tenant);
      }
      addTearDown(() async {
        await TomTenancy.reset();
        for (final schema in schemas) {
          await TestDatabase.dropSchema(base.datasource, schema);
        }
        await base.datasource.executeCommand(
          'DROP TABLE IF EXISTS $defaultProtocolStateTable',
        );
        root.deleteSync(recursive: true);
      });
    });

    setUp(() async {
      if (!reachable) return;
      now = DateTime.utc(2027, 1, 1, 12);
      for (final tenant in ['psacme', 'psglobex']) {
        await inTenant(tenant, () => node().deleteAll());
      }
    });

    tearDownAll(() async {
      if (reachable) await TestDatabase.reset();
    });

    test('PSDB-01: a code put on one node is taken once, on either', () async {
      await inTenant('psacme', () async {
        final a = node();
        final b = node();
        expect(
          await a.put(code, 'c1', const {
            'client': 'app',
            'nonce': 'n',
          }, lifetime: minute),
          isTrue,
        );
        expect(await b.take(code, 'c1'), {'client': 'app', 'nonce': 'n'});
        expect(await a.take(code, 'c1'), isNull);
        expect(await b.take(code, 'c1'), isNull);

        // Two nodes racing on one code: exactly one answers it, every time.
        for (var i = 0; i < 20; i++) {
          await a.put(code, 'race-$i', {'i': i}, lifetime: minute);
          final answers = await Future.wait([
            a.take(code, 'race-$i'),
            b.take(code, 'race-$i'),
          ]);
          expect(answers.whereType<Map<String, Object?>>(), hasLength(1));
        }
      });
    });

    test(
      'PSDB-06: read answers an entry on any node without taking it',
      () async {
        await inTenant('psacme', () async {
          const grant = TomProtocolStateKind.refreshGrant;
          final a = node();
          final b = node();
          await a.put(grant, 'family', const {
            'client_id': 'app',
          }, lifetime: minute);
          expect(await b.read(grant, 'family'), {'client_id': 'app'});
          expect(await a.read(grant, 'family'), {'client_id': 'app'});
          expect(await b.read(code, 'family'), isNull);
          now = now.add(const Duration(minutes: 5));
          expect(await a.read(grant, 'family'), isNull);
        });
        await inTenant('psglobex', () async {
          expect(
            await node().read(TomProtocolStateKind.refreshGrant, 'family'),
            isNull,
          );
        });
      },
    );

    test('PSDB-02: a pushed-request URI and once-ids are taken or accepted '
        'once across nodes', () async {
      await inTenant('psacme', () async {
        final a = node();
        final b = node();
        await a.put(
          TomProtocolStateKind.parRequestUri,
          'urn:ietf:params:oauth:request_uri:r1',
          const {'scope': 'openid'},
          lifetime: minute,
        );
        expect(
          await b.take(
            TomProtocolStateKind.parRequestUri,
            'urn:ietf:params:oauth:request_uri:r1',
          ),
          {'scope': 'openid'},
        );
        for (final kind in [
          TomProtocolStateKind.dpopProof,
          TomProtocolStateKind.clientAssertion,
          TomProtocolStateKind.logoutToken,
          TomProtocolStateKind.securityEventToken,
        ]) {
          expect(await a.acceptOnce(kind, 'id-1', lifetime: minute), isTrue);
          expect(await b.acceptOnce(kind, 'id-1', lifetime: minute), isFalse);
          expect(await a.acceptOnce(kind, 'id-1', lifetime: minute), isFalse);
        }
        // Concurrent first presentations: one wins.
        final accepted = await Future.wait([
          a.acceptOnce(
            TomProtocolStateKind.dpopProof,
            'race',
            lifetime: minute,
          ),
          b.acceptOnce(
            TomProtocolStateKind.dpopProof,
            'race',
            lifetime: minute,
          ),
        ]);
        expect(accepted.where((x) => x), hasLength(1));
      });
    });

    test(
      'PSDB-03: entries expire after their lifetime plus the skew',
      () async {
        await inTenant('psacme', () async {
          final a = node();
          await a.put(code, 'in-time', const {}, lifetime: minute);
          await a.put(code, 'late', const {}, lifetime: minute);
          await a.acceptOnce(
            TomProtocolStateKind.dpopProof,
            'j',
            lifetime: minute,
          );
          now = now.add(const Duration(seconds: 89));
          expect(await node().take(code, 'in-time'), isNotNull);
          expect(
            await node().acceptOnce(
              TomProtocolStateKind.dpopProof,
              'j',
              lifetime: minute,
            ),
            isFalse,
          );
          now = now.add(const Duration(seconds: 2));
          expect(await node().take(code, 'late'), isNull);
          expect(
            await node().acceptOnce(
              TomProtocolStateKind.dpopProof,
              'j',
              lifetime: minute,
            ),
            isTrue,
            reason: 'expired, so new again',
          );
          expect(await a.expire(), greaterThanOrEqualTo(1));
        });
      },
    );

    test(
      "PSDB-04: two tenants' entries never meet, each in its placement",
      () async {
        await inTenant(
          'psacme',
          () =>
              node().put(code, 'shared', const {'t': 'acme'}, lifetime: minute),
        );
        await inTenant(
          'psglobex',
          () => node().put(code, 'shared', const {
            't': 'globex',
          }, lifetime: minute),
        );
        expect(await inTenant('psglobex', () => node().take(code, 'shared')), {
          't': 'globex',
        });
        expect(
          await inTenant('psglobex', () => node().take(code, 'shared')),
          isNull,
        );
        expect(await inTenant('psacme', () => node().take(code, 'shared')), {
          't': 'acme',
        });

        // The schema tenant's rows are in its own schema, the shared tenant's
        // in the base schema under its id; no key is stored in clear.
        await inTenant(
          'psglobex',
          () => node().put(code, 'g2', const {}, lifetime: minute),
        );
        await inTenant(
          'psacme',
          () => node().put(code, 'a2', const {}, lifetime: minute),
        );
        final inBase = await (base.datasource as TomSqlDatasource)
            .executeResult(
              'SELECT tenant, state_key FROM $defaultProtocolStateTable',
            );
        expect(inBase.rows.map((r) => r.text('tenant')), ['psacme']);
        expect(
          inBase.rows.single.text('state_key'),
          protocolStateKeyHash('a2'),
        );
        final globex = tenancy.routeForMaintenance(
          'psglobex',
          TomDataSourceInfo.getBaseDataSourceInfo('main')!,
        );
        final inSchema = await (globex.datasource as TomSqlDatasource)
            .executeResult('SELECT tenant FROM $defaultProtocolStateTable');
        expect(inSchema.rows.map((r) => r.text('tenant')), ['psglobex']);
      },
    );

    test('PSDB-05: a backup leaves the state out, and a restore brings back '
        'no used code or id', () async {
      await inTenant('psacme', () async {
        final a = node();
        await a.put(code, 'taken-after-backup', const {}, lifetime: minute);
        await a.acceptOnce(
          TomProtocolStateKind.dpopProof,
          'used',
          lifetime: minute,
        );
      });

      final backup = await tenancy.exportTenant('psacme');
      expect(
        backup.tables.map((t) => t.table),
        isNot(contains(defaultProtocolStateTable)),
      );

      await inTenant('psacme', () async {
        expect(await node().take(code, 'taken-after-backup'), isNotNull);
        await node().put(code, 'put-after-backup', const {}, lifetime: minute);
      });

      // A backup that does carry the table (an older or a hand-made one)
      // is not written either.
      final carrying = TomTenantBackup(
        tenant: backup.tenant,
        type: backup.type,
        isolation: backup.isolation,
        takenAt: backup.takenAt,
        tables: [
          ...backup.tables,
          TomTenantTableBackup(
            datasource: 'main',
            table: defaultProtocolStateTable,
            tenantColumn: 'tenant',
            columns: const [
              TomTenantColumn('tenant', 'varchar'),
              TomTenantColumn('kind', 'varchar'),
              TomTenantColumn('state_key', 'varchar'),
              TomTenantColumn('payload', 'text'),
              TomTenantColumn('not_after', 'datetime'),
            ],
            rows: [
              [
                'psacme',
                TomProtocolStateKind.authorizationCode.wireName,
                protocolStateKeyHash('taken-after-backup'),
                '{}',
                '2027-01-01 12:00:30.000000',
              ],
            ],
          ),
        ],
      );
      final restored = await tenancy.importTenant(carrying, replace: true);
      expect(restored.keys, isNot(contains('main/$defaultProtocolStateTable')));

      await inTenant('psacme', () async {
        expect(await node().take(code, 'taken-after-backup'), isNull);
        expect(
          await node().acceptOnce(
            TomProtocolStateKind.dpopProof,
            'used',
            lifetime: minute,
          ),
          isFalse,
        );
        expect(await node().take(code, 'put-after-backup'), isNotNull);
      });
    });
  }, skip: skipReason);
}
