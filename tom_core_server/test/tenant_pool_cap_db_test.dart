/// The cap on the connections of a node's tenant pools
/// (`tenancy.pool.maxTotal`) against a real MariaDB or PostgreSQL: fifty
/// schema tenants served under a cap of ten connections, one statement at a
/// time and all at once, and a tenant that needs a connection while the cap
/// is used taking the longest-idle connection of another tenant.
///
/// The cap is a [TomConnectionBudget] the tenant pools share; how it decides
/// which connection to close and how long to wait is
/// `connection_pool_test.dart`. Here it is what the database server sees.
///
/// The whole file is `@Tags(['db'])` and skips itself when no database is
/// reachable; `testkit :test --profile db` and `--profile db-postgres` start
/// one.
@Tags(['db'])
library;

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/test_database.dart';

const _tenantCount = 50;
const _cap = 10;

void main() async {
  final reachable = await TestDatabase.isReachable();
  final String? skipReason = reachable
      ? null
      : 'No ${TestDatabase.engine} server reachable on '
            '${TestDatabase.host}:${TestDatabase.port} — start one with '
            'testkit :test --profile db or --profile db-postgres';

  group('the cap on the tenant pools of a node', () {
    late TomDataSourceInfo main;
    late TomTenancy tenancy;
    late TomConnectionBudget budget;
    final ids = [for (var i = 0; i < _tenantCount; i++) 'pc$i'];
    final pools = <String, TomDataSourceInfo>{};
    // Kept across the two installations, as a node reads it when it starts.
    final registry = TomMemoryTenantRegistry();

    TomTenancy deployment() => TomTenancy(
      tenants: const [],
      registry: registry,
      datasources: {'main'},
      createSchemas: true,
      // Idle connections are kept for a minute: every connection a statement
      // needs past the cap has to be taken from another tenant.
      pool: const TomTenantPoolSettings(
        perTenant: 2,
        idleTimeout: Duration(minutes: 1),
        maxTotal: _cap,
      ),
    );

    Future<void> routePools() async {
      for (final id in ids) {
        pools[id] = await tenancy.runFor(
          id,
          () async => TomDataSourceInfo.getDataSourceInfo('main')!,
        );
      }
    }

    String schemaOf(String id) => '${TestDatabase.databaseName}_$id';

    int openOf(String id) =>
        (pools[id]!.datasource as TomSqlDatasource).openConnectionCount;

    int openTotal() => ids.map(openOf).fold(0, (a, b) => a + b);

    /// The connections the server has open into the tenants' schemas — on
    /// MariaDB, where a tenant's schema is its connection's database; `null`
    /// on PostgreSQL, whose sessions do not show their `search_path`.
    Future<int?> serverConnections() async {
      if (TestDatabase.isPostgres) return null;
      return (await main.datasource.executeQuery<TomCountResult>(
        'SELECT COUNT(*) AS count FROM information_schema.PROCESSLIST '
        'WHERE DB LIKE :prefix',
        {'prefix': '${TestDatabase.databaseName}_pc%'},
      )).single.count;
    }

    // The suite's database — on PostgreSQL holding the tenants' schemas — is
    // dropped by the outer group's teardown, which runs after the inner
    // group's has dropped the schemas.
    setUpAll(() async {
      initializeReflection();
      await TestDatabase.register();
      await TomDataSourceInfo.initializeDatasourceInfo(<String, dynamic>{
        'main': TestDatabase.datasourceConfig[TestDatabase.datasourceName],
      });
      main = TomDataSourceInfo.getBaseDataSourceInfo('main')!;
    });

    tearDownAll(() async {
      if (reachable) await TestDatabase.reset();
    });

    group('with fifty schema tenants', () {
      setUpAll(() async {
        for (final id in ids) {
          await TestDatabase.dropSchema(main.datasource, schemaOf(id));
        }
        tenancy = deployment();
        await TomTenancy.install(tenancy);
        budget = tenancy.connectionBudget!;
        for (final id in ids) {
          await tenancy.addTenant(
            TomTenant(id, isolation: TomTenantIsolation.schema),
          );
        }
        await routePools();
      });

      tearDownAll(() async {
        if (!reachable) return;
        await TomTenancy.reset();
        for (final id in ids) {
          await TestDatabase.dropSchema(main.datasource, schemaOf(id));
        }
      });

      test('PC-1: fifty schema tenants stay under the cap, one statement at a '
          'time and all at once', () async {
        expect(openTotal(), lessThanOrEqualTo(_cap));
        final evictionsBefore = budget.evictions;
        for (final id in ids) {
          await pools[id]!.datasource.executeQuery<TomCountResult>(
            'SELECT 1 AS count',
          );
          expect(openTotal(), lessThanOrEqualTo(_cap), reason: 'after $id');
        }
        expect(
          budget.evictions - evictionsBefore,
          greaterThanOrEqualTo(_tenantCount - _cap),
          reason: 'past the tenth tenant, each took another\'s idle connection',
        );
        expect(
          await serverConnections(),
          anyOf(isNull, lessThanOrEqualTo(_cap)),
        );

        // Every tenant, three statements each, at once.
        var peak = 0;
        var serverPeak = 0;
        await Future.wait([
          for (final id in ids)
            for (var i = 0; i < 3; i++)
              pools[id]!.datasource
                  .executeQuery<TomCountResult>('SELECT 1 AS count')
                  .then((_) {
                    final open = openTotal();
                    if (open > peak) peak = open;
                  }),
          // The server's own count, sampled while the statements run.
          () async {
            for (var i = 0; i < 20; i++) {
              final n = await serverConnections();
              if (n != null && n > serverPeak) serverPeak = n;
              await Future<void>.delayed(const Duration(milliseconds: 5));
            }
          }(),
        ]);
        printOnFailure(
          'PC-1: peak $peak driver connections, $serverPeak on the server, '
          '${budget.evictions} evictions',
        );
        expect(peak, lessThanOrEqualTo(_cap));
        expect(serverPeak, lessThanOrEqualTo(_cap));
        expect(budget.inUse, lessThanOrEqualTo(_cap));
        expect(budget.waitingCount, 0);
      }, skip: skipReason);

      test('PC-2: under the cap, a request for one tenant takes the idle '
          'connection of another', () async {
        // The node starts again: the tenants' pools open without a
        // connection. Then ten tenants each take one, in order, and keep it
        // idle; the cap is used up.
        tenancy = deployment();
        await TomTenancy.install(tenancy);
        budget = tenancy.connectionBudget!;
        await routePools();
        expect(openTotal(), 0);
        final holders = ids.sublist(0, _cap);
        for (final id in holders) {
          await pools[id]!.datasource.executeQuery<TomCountResult>(
            'SELECT 1 AS count',
          );
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        expect(holders.map(openOf), everyElement(1));
        expect(budget.inUse, _cap);
        final newcomer = ids.last;
        expect(openOf(newcomer), 0);
        final evictionsBefore = budget.evictions;

        await pools[newcomer]!.datasource.executeQuery<TomCountResult>(
          'SELECT 1 AS count',
        );

        expect(openOf(newcomer), 1);
        expect(openOf(holders.first), 0, reason: 'the longest idle went');
        expect(holders.skip(1).map(openOf), everyElement(1));
        expect(budget.inUse, _cap);
        expect(budget.evictions, evictionsBefore + 1);
        expect(
          await serverConnections(),
          anyOf(isNull, lessThanOrEqualTo(_cap)),
        );
      }, skip: skipReason);
    }, skip: skipReason);
  }, skip: skipReason);
}
