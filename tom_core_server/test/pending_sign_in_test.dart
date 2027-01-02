/// The pending sign-in: the record a local sign-in keeps on the server while a
/// second factor is answered or enrolled, and its in-memory store.
///
/// The flow scenarios (`fixtures/pending_sign_in_scenarios.dart`) run here
/// over one in-memory store; `pending_sign_in_db_test.dart` runs them over two
/// SQL stores on one database — two nodes.
library;

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

import 'fixtures/pending_sign_in_scenarios.dart';

TomPendingSignIn _record({
  String id = 'p-1',
  String? tenant,
  required DateTime now,
  Duration life = const Duration(minutes: 5),
}) => TomPendingSignIn(
  id: id,
  tenant: tenant,
  username: 'alice',
  step: TomPendingStep.challenge,
  createdAt: now,
  expiresAt: now.add(life),
  attemptsAllowed: 3,
  challengeType: 'email',
  verificationData: const {'salt': 's', 'hash': 'h'},
);

void main() {
  group('TomMemoryPendingSignInStore', () {
    late TomMemoryPendingSignInStore store;
    final now = DateTime.utc(2027, 1, 1, 12);

    setUp(() => store = TomMemoryPendingSignInStore());

    test('an update is a compare-and-swap on the version', () async {
      await store.insert(_record(now: now));
      final read = (await store.read(null, 'p-1'))!;

      final first = await store.update(read.copyWith(attempts: 1));
      expect(first!.version, read.version + 1);
      expect(
        await store.update(read.copyWith(attempts: 1)),
        isNull,
        reason: 'a second writer holding the old version loses',
      );
      expect((await store.read(null, 'p-1'))!.attempts, 1);
    });

    test('a record is taken once', () async {
      await store.insert(_record(now: now));
      expect(await store.take(null, 'p-1'), isTrue);
      expect(await store.take(null, 'p-1'), isFalse);
      expect(await store.read(null, 'p-1'), isNull);
    });

    test('another tenant\'s record is not found', () async {
      await store.insert(_record(tenant: 'acme', now: now));
      expect(await store.read('globex', 'p-1'), isNull);
      expect(await store.read(null, 'p-1'), isNull);
      expect(await store.take('globex', 'p-1'), isFalse);
      expect(await store.read('acme', 'p-1'), isNotNull);
    });

    test('a lapsed record is still read, and purged', () async {
      await store.insert(_record(now: now, life: const Duration(minutes: 1)));
      final lapsed = (await store.read(null, 'p-1'))!;
      expect(lapsed.isExpired(now.add(const Duration(minutes: 2))), isTrue);
      expect(await store.purgeExpired(now.add(const Duration(minutes: 2))), 1);
      expect(store.size, 0);
    });

    test('the details round-trip through toData and fromParts', () {
      final record = _record(now: now).copyWith(
        attempts: 2,
        offer: const Tom2FAEnrolmentOffer(
          type: 'email',
          enrolmentData: {'hash': 'h2'},
        ),
      );
      final back = TomPendingSignIn.fromParts(
        id: record.id,
        tenant: record.tenant,
        username: record.username,
        step: record.step,
        createdAt: record.createdAt,
        expiresAt: record.expiresAt,
        version: record.version,
        attempts: record.attempts,
        data: record.toData(),
      );
      expect(back.attemptsLeft, 1);
      expect(back.verificationData, record.verificationData);
      expect(back.offer!.enrolmentData, {'hash': 'h2'});
      expect(back.challengeType, 'email');
    });

    test('resolve answers the installed store, else the shared one', () {
      TomBean.resetBeanContext();
      addTearDown(TomBean.resetBeanContext);
      expect(
        TomPendingSignInStore.resolve(),
        same(TomMemoryPendingSignInStore.shared),
      );
      TomBean.overrideWithType<TomPendingSignInStore>(store);
      expect(TomPendingSignInStore.resolve(), same(store));
    });

    test('a SQL store on an unregistered data source is refused', () {
      expect(
        () => TomSqlPendingSignInStore.named('no-such-datasource'),
        throwsA(
          isA<TomServerException>().having(
            (e) => e.key,
            'key',
            'pending_sign_in.store.unknown_datasource',
          ),
        ),
      );
    });

    test('ids are random and long', () {
      final ids = {for (var i = 0; i < 100; i++) TomPendingSignIns.newId()};
      expect(ids, hasLength(100));
      expect(ids.first.length, greaterThanOrEqualTo(43));
    });

    test('a test clock reads the expiry as the server does', () {
      final clock = TomTestClock(now).install();
      final record = _record(now: now, life: const Duration(minutes: 1));
      expect(record.isExpired(), isFalse);
      clock.advance(const Duration(minutes: 1));
      expect(record.isExpired(), isTrue);
    });
  });

  group('the flow over one process', () {
    final store = TomMemoryPendingSignInStore();
    pendingSignInScenarios(nodeA: () => store..clear(), nodeB: () => store);
  });
}
