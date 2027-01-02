/// The pending sign-in across nodes: two [TomSqlPendingSignInStore] instances
/// on one database — what two nodes of a cluster are — with every sign-in
/// step begun on one and answered on the other.
///
/// Needs a database server: `testkit :test --profile db` (MariaDB) or
/// `--profile db-postgres`; skips itself when none is reachable.
@Tags(['db'])
library;

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/pending_sign_in_scenarios.dart';
import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/test_database.dart';

TomPendingSignIn _record(String id, {String? tenant, required DateTime now}) =>
    TomPendingSignIn(
      id: id,
      tenant: tenant,
      username: 'alice',
      step: TomPendingStep.challenge,
      createdAt: now,
      expiresAt: now.add(const Duration(minutes: 5)),
      attemptsAllowed: 3,
      challengeType: 'email',
      verificationData: const {'salt': 's', 'hash': 'h'},
    );

void main() async {
  final reachable = await TestDatabase.isReachable();
  final String? skipReason = reachable
      ? null
      : 'No ${TestDatabase.engine} server reachable on '
            '${TestDatabase.host}:${TestDatabase.port} — start one with '
            'testkit :test --profile db or --profile db-postgres';

  group('the pending sign-in shared by two nodes', () {
    late TomDataSourceInfo dsi;

    setUpAll(() async {
      initializeReflection();
      dsi = await TestDatabase.register();
      // Dropped, not emptied: the store creates the table on first use, so a
      // table of an earlier run's DDL would otherwise stay.
      await dsi.datasource.executeCommand(
        'DROP TABLE IF EXISTS $defaultPendingSignInTable',
      );
    });

    tearDownAll(TestDatabase.reset);

    TomSqlPendingSignInStore node() => TomSqlPendingSignInStore(dsi.datasource);

    group('the store', () {
      setUp(() => node().deleteAll());

      test('a record written on one node is read, spent and taken on the '
          'other, once', () async {
        final a = node();
        final b = node();
        final now = DateTime.utc(2027, 1, 1, 12, 0, 0, 123);
        await a.insert(_record('p-1', now: now));

        final read = (await b.read(null, 'p-1'))!;
        expect(read.expiresAt, now.add(const Duration(minutes: 5)));
        expect(read.verificationData, {'salt': 's', 'hash': 'h'});

        final spent = await b.update(read.copyWith(attempts: 1));
        expect(spent!.version, read.version + 1);
        expect(
          await a.update(read.copyWith(attempts: 1)),
          isNull,
          reason: 'the node holding the old version loses the race',
        );
        expect((await a.read(null, 'p-1'))!.attempts, 1);

        expect(await a.take(null, 'p-1'), isTrue);
        expect(await b.take(null, 'p-1'), isFalse);
      });

      test(
        'tenants are separate, and a purge takes a tenant\'s records',
        () async {
          final a = node();
          final now = DateTime.now().toUtc();
          await a.insert(_record('p-1', tenant: 'acme', now: now));
          await a.insert(_record('p-2', tenant: 'globex', now: now));

          expect(await a.read('globex', 'p-1'), isNull);
          expect(await a.read(null, 'p-1'), isNull);
          expect(await a.purgeTenant('acme'), 1);
          expect(await a.read('acme', 'p-1'), isNull);
          expect(await a.read('globex', 'p-2'), isNotNull);
        },
      );

      test('lapsed records are swept', () async {
        final a = node();
        final now = DateTime.now().toUtc();
        await a.insert(
          _record('p-1', now: now.subtract(const Duration(hours: 1))),
        );
        await a.insert(_record('p-2', now: now));
        expect(await a.purgeExpired(now), 1);
        expect(await a.read(null, 'p-2'), isNotNull);
      });
    });

    group('the flow', () {
      pendingSignInScenarios(
        prepare: () => node().deleteAll(),
        nodeA: node,
        nodeB: node,
      );
    });
  }, skip: skipReason);
}
