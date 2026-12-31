/// Against a real MariaDB or PostgreSQL: the lease lock's clock-skew check —
/// a node whose clock is two minutes off takes no lease and renews none — and
/// the job store's run history — the last success of a job survives the
/// purge of the queue and the retention of the archive.
///
/// The whole file is `@Tags(['db'])` and skips itself when no database is
/// reachable; `testkit :test --profile db` and `--profile db-postgres` start
/// one.
@Tags(['db'])
library;

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/test_database.dart';

void main() async {
  final reachable = await TestDatabase.isReachable();
  final String? skipReason = reachable
      ? null
      : 'No ${TestDatabase.engine} server reachable on '
            '${TestDatabase.host}:${TestDatabase.port} — start one with '
            'testkit :test --profile db or --profile db-postgres';

  late TomDataSourceInfo dsi;

  setUpAll(() async {
    if (!reachable) return;
    initializeReflection();
    dsi = await TestDatabase.register();
  });

  tearDownAll(() async {
    if (reachable) await TestDatabase.reset();
  });

  group('the clock-skew check before a lease', () {
    DateTime drifted() => tomSystemNow().add(const Duration(minutes: 2));

    test('CS-1: a node whose clock is two minutes ahead takes no lease and '
        'renews none', () async {
      final inStep = TomSqlLeaseLock(dsi.datasource);
      final lease = await inStep.acquire(
        'cs1-renew',
        'node-a',
        const Duration(minutes: 5),
      );
      expect(lease, isNotNull);

      final ahead = TomSqlLeaseLock(dsi.datasource, systemClock: drifted);
      expect(
        await ahead.acquire('cs1', 'node-b', const Duration(minutes: 5)),
        isNull,
      );
      expect(
        ahead.clockSkew!.inSeconds,
        inInclusiveRange(119, 121),
        reason: 'measured against the database server, not assumed',
      );
      expect(await ahead.renew(lease!, const Duration(minutes: 5)), isNull);
      expect(
        (await inStep.inspect('cs1')).lease,
        isNull,
        reason: 'nothing was written for the refused lease',
      );
    }, skip: skipReason);

    test('CS-2: a node in step takes its lease whatever the framework clock '
        'says', () async {
      // The framework clock a test installation sets is two years off; the
      // check compares the node's real clock with the database's.
      TomTestClock(DateTime.utc(2028, 1, 1)).install();
      final lock = TomSqlLeaseLock(dsi.datasource);
      expect(
        await lock.acquire('cs2', 'node-a', const Duration(minutes: 5)),
        isNotNull,
      );
      expect(lock.clockSkew!.abs(), lessThan(const Duration(seconds: 2)));
      final off = TomSqlLeaseLock(dsi.datasource, maxClockSkew: null);
      expect(
        await off.acquire('cs2b', 'node-a', const Duration(minutes: 5)),
        isNotNull,
      );
      expect(off.clockSkew, isNull, reason: 'the check is off');
    }, skip: skipReason);
  }, skip: skipReason);

  group('the last success of a job', () {
    late TomSqlJobStore store;

    setUp(() async {
      if (!reachable) return;
      store = TomSqlJobStore(dsi.datasource);
      await store.ensureSchema();
      await store.deleteAll();
      await TestDatabase.execute(
        dsi.datasource,
        'DELETE FROM $defaultJobRunArchiveTable',
      );
    });

    /// Enqueues a run of [job] at [at] and ends it as [succeed] says.
    Future<void> runOnce(String job, DateTime at, {bool succeed = true}) async {
      await store.enqueue(
        TomJobRun(
          id: '$job-${at.millisecondsSinceEpoch}',
          jobName: job,
          scheduledFor: at,
          runAt: at,
        ),
      );
      final claim = (await store.claimDue(at, 'node-a')).single;
      if (succeed) {
        await store.complete(claim, at.add(const Duration(seconds: 1)));
      } else {
        await store.fail(claim, 'boom', at);
      }
    }

    test('LS-1: answers the latest success, not the latest run, and keeps it '
        'through the purge and the archive retention', () async {
      final t0 = DateTime.utc(2026, 12, 1);
      await runOnce('nightly', t0);
      await runOnce('nightly', t0.add(const Duration(days: 1)));
      await runOnce('nightly', t0.add(const Duration(days: 2)), succeed: false);
      expect(
        await store.lastWindow('nightly'),
        t0.add(const Duration(days: 2)),
        reason: 'lastWindow answers whatever the outcome',
      );
      final latest = (await store.lastSuccess('nightly'))!;
      expect(latest.scheduledFor, t0.add(const Duration(days: 1)));
      expect(latest.state, TomJobRunState.succeeded);

      // The queue is purged: the runs move to the archive.
      await store.purgeFinished(t0.add(const Duration(days: 30)));
      expect(await store.all(), isEmpty);
      expect(
        (await store.lastSuccess('nightly'))!.scheduledFor,
        t0.add(const Duration(days: 1)),
        reason: 'read from the archive',
      );

      // The archive's retention removes everything but the last success.
      final removed = await store.purgeArchive(DateTime.utc(2100));
      expect(removed, 2);
      expect(
        (await store.lastSuccess('nightly'))!.scheduledFor,
        t0.add(const Duration(days: 1)),
      );
      expect(await store.lastSuccess('weekly'), isNull);
    }, skip: skipReason);

    test('LS-2: per tenant, or across tenants', () async {
      final t0 = DateTime.utc(2026, 12, 1);
      await store.enqueue(
        TomJobRun(
          id: 'acme-1',
          jobName: 'report',
          scheduledFor: t0,
          runAt: t0,
          tenant: 'acme',
        ),
      );
      final claim = (await store.claimDue(t0, 'node-a')).single;
      await store.complete(claim, t0);
      expect(await store.lastSuccess('report'), isNull);
      expect((await store.lastSuccess('report', tenant: 'acme'))!.id, 'acme-1');
      expect(
        (await store.lastSuccess('report', anyTenant: true))!.id,
        'acme-1',
      );
    }, skip: skipReason);
  }, skip: skipReason);
}
