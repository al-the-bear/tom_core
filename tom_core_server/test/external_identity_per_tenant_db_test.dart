/// One provider account in two tenants, with the persistent stores against a
/// real database, under each of the three isolation models: the cases of
/// `external_identity_per_tenant_test.dart`. Under `schema` and `database`
/// isolation the tables are each tenant's own; under `shared` both tenants'
/// rows sit in one table, kept apart by `tenant_id` leading the unique key.
///
/// The whole file is `@Tags(['db'])` and skips itself when no database is
/// reachable; `tool/run_db_tests.sh` or `tool/run_db_tests_postgres.sh` starts
/// one.
@Tags(['db'])
library;

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/external_identity_cases.dart';
import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/test_database.dart';

void main() async {
  setUpAll(initializeReflection);

  final reachable = await TestDatabase.isReachable();
  final String? skipReason = reachable
      ? null
      : 'No ${TestDatabase.engine} server reachable on '
            '${TestDatabase.host}:${TestDatabase.port} — start one with '
            'tool/run_db_tests.sh or tool/run_db_tests_postgres.sh';

  group('the persistent stores (DB-backed)', skip: skipReason, () {
    late TomDataSourceInfo base;

    setUpAll(() async {
      if (!reachable) return;
      base = await TestDatabase.register();
      // The entities declare `datasource: 'main'`, registered as a data source
      // of its own so tenancy can route it: a schema or a database per tenant.
      await TomDataSourceInfo.initializeDatasourceInfo(<String, dynamic>{
        'main': TestDatabase.datasourceConfig[TestDatabase.datasourceName],
      });
      // The grants are encrypted under the field keyring.
      await TomFieldEncryption.install(
        TomFieldKeyring(
          store: TomMemoryDataKeyStore(),
          keys: [TomAesKeyEncryptionKey('kek-1', List.filled(32, 7))],
        ),
      );
    });

    tearDownAll(() async {
      if (!reachable) return;
      TomFieldEncryption.reset();
      await TomTenancy.reset();
      await TestDatabase.reset();
    });

    for (final isolation in TomTenantIsolation.values) {
      group('with tenants isolated by ${isolation.name}', () {
        late TomTenancy tenancy;
        final extraDatabases = <String>[];

        TomDataSourceInfo main() =>
            TomDataSourceInfo.getDataSourceInfo('main')!;

        setUpAll(() async {
          if (!reachable) return;
          TomTenant tenant(String id) {
            if (isolation != TomTenantIsolation.database) {
              return TomTenant(id, isolation: isolation);
            }
            final database = '${TestDatabase.databaseName}_eidb$id';
            extraDatabases.add(database);
            return TomTenant(
              id,
              isolation: isolation,
              datasources: {
                'main': {
                  ...(TestDatabase.datasourceConfig[TestDatabase.datasourceName]
                          as Map)
                      .cast<String, Object>(),
                  'databaseName': database,
                },
              },
            );
          }

          final tenants = [tenant('acme'), tenant('globex')];
          if (isolation == TomTenantIsolation.schema) {
            for (final id in ['acme', 'globex']) {
              extraDatabases.add('${TestDatabase.databaseName}_$id');
            }
          }
          if (isolation == TomTenantIsolation.database) {
            for (final database in extraDatabases) {
              await TestDatabase.createDatabase(base.datasource, database);
            }
          }
          tenancy = TomTenancy(
            tenants: tenants,
            datasources: {'main'},
            createSchemas: true,
          );
          await TomTenancy.install(tenancy);
          await tenancy.forEachTenant((_) async {
            await TestDatabase.execute(
              main().datasource,
              TomExternalIdentityLink.createTableSql,
            );
            await TestDatabase.execute(
              main().datasource,
              TomExternalIdentityToken.createTableSql,
            );
          });
        });

        tearDownAll(() async {
          if (!reachable) return;
          await TomTenancy.reset();
          for (final database in extraDatabases) {
            if (isolation == TomTenantIsolation.database) {
              await TestDatabase.dropDatabase(base.datasource, database);
            } else {
              await TestDatabase.dropSchema(base.datasource, database);
            }
          }
        });

        late TomPersistentOAuthTokenStore tokens;
        late TomPersistentExternalIdentityStore identities;

        setUp(() async {
          if (!reachable) return;
          await tenancy.forEachTenant((_) async {
            await main().datasource.executeCommand(
              'DELETE FROM tom_external_identity_token',
            );
            await main().datasource.executeCommand(
              'DELETE FROM tom_external_identity',
            );
          });
          tokens = TomPersistentOAuthTokenStore(
            TomExternalIdentityTokenRepository(),
          );
          identities = TomPersistentExternalIdentityStore(
            TomExternalIdentityLinkRepository(),
            tokenStore: tokens,
          );
        });

        externalIdentityPerTenantCases(
          identities: () => identities,
          tokens: () => tokens,
          runFor: <T>(tenant, body) => tenancy.runFor(tenant, body),
        );

        if (isolation == TomTenantIsolation.shared) {
          test('EI-4: under shared isolation both links are rows of one table, '
              'told apart by tenant_id', () async {
            await tenancy.runFor('acme', () async {
              await identities.link(sharedExternalIdentity, 'alice');
            });
            await tenancy.runFor('globex', () async {
              await identities.link(sharedExternalIdentity, 'gus');
            });
            final result = await (base.datasource as TomSqlDatasource)
                .executeResult(
                  'SELECT tenant_id, local_username FROM tom_external_identity '
                  'ORDER BY tenant_id',
                );
            expect(
              [
                for (final row in result.rows)
                  '${row.text('tenant_id')}:${row.text('local_username')}',
              ],
              ['acme:alice', 'globex:gus'],
            );
          });
        }
      });
    }
  });
}
