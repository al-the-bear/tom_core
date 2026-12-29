/// The shared TOTP step store and passkey challenge store against the
/// database the DB suites run against: a code claimed through one node's
/// store is refused through another's, a later step wins, a lapsed record is
/// claimed again; a passkey challenge issued by one node is spent once on
/// another; an interim two-factor token answered through one node refused
/// through another; the pace of second-factor sends held across nodes; a
/// workload identity proof accepted by one node refused by another; and
/// [TomSqlAuthenticationStores.install] puts all six shared stores behind
/// their seams.
///
/// The whole file is `@Tags(['db'])` and skips itself when no database is
/// reachable; `testkit :test --profile db` starts one.
@Tags(['db'])
library;

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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

  late TomDataSource datasource;

  setUpAll(() async {
    if (!reachable) return;
    initializeReflection();
    datasource = (await TestDatabase.register()).datasource;
    await datasource.executeCommand(
      'DROP TABLE IF EXISTS $defaultTotpStepTable',
    );
    await datasource.executeCommand(
      'DROP TABLE IF EXISTS $defaultKeyChallengeTable',
    );
    await datasource.executeCommand(
      'DROP TABLE IF EXISTS $defaultTwoFactorAttemptTable',
    );
    await datasource.executeCommand(
      'DROP TABLE IF EXISTS $defaultTwoFactorSendTable',
    );
    await datasource.executeCommand(
      'DROP TABLE IF EXISTS $defaultWorkloadProofTable',
    );
  });

  tearDownAll(() async {
    if (!reachable) return;
    TomBean.resetBeanContext();
    await TestDatabase.reset();
  });

  group('TomSqlTotpStepStore', () {
    setUp(() async => TomSqlTotpStepStore(datasource).deleteAll());

    test('TSD-1: a code claimed through one node is refused through another; '
        'a later step wins once', () async {
      final nodeA = TomSqlTotpStepStore(datasource);
      final nodeB = TomSqlTotpStepStore(datasource);
      final window = tomNow().add(const Duration(minutes: 2));
      expect(await nodeA.claim('acme/u1', 1000, window), isTrue);
      expect(await nodeB.claim('acme/u1', 1000, window), isFalse);
      expect(
        await nodeB.claim('acme/u1', 999, window),
        isFalse,
        reason: 'an older code in the window',
      );
      expect(await nodeB.claim('acme/u1', 1001, window), isTrue);
      expect(await nodeA.claim('acme/u1', 1001, window), isFalse);
      expect(
        await nodeA.claim('globex/u1', 1000, window),
        isTrue,
        reason: 'another account',
      );
    });

    test('TSD-2: two claims racing with one code: exactly one wins', () async {
      final window = tomNow().add(const Duration(minutes: 2));
      for (var round = 0; round < 5; round++) {
        final results = await Future.wait([
          for (var node = 0; node < 4; node++)
            TomSqlTotpStepStore(
              datasource,
            ).claim('race/u1', 2000 + round, window),
        ]);
        expect(results.where((won) => won), hasLength(1), reason: '$results');
      }
    });

    test('TSD-3: a record whose step left the window is claimed again and '
        'swept', () async {
      final store = TomSqlTotpStepStore(datasource);
      final lapsed = tomNow().subtract(const Duration(seconds: 1));
      expect(await store.claim('acme/u2', 3000, lapsed), isTrue);
      final window = tomNow().add(const Duration(minutes: 2));
      expect(await store.claim('acme/u2', 2999, window), isTrue);
      expect(await store.claim('acme/u2', 2999, window), isFalse);
      expect(await store.claim('acme/u3', 1, lapsed), isTrue);
      expect(await store.expire(), 1);
    });
  }, skip: skipReason);

  group('TomSqlPasskeyChallengeStore', () {
    setUp(() async => TomSqlPasskeyChallengeStore(datasource).deleteAll());

    test('PCD-1: a challenge issued by one node is spent once on another; a '
        'lapsed or unknown one not at all', () async {
      final nodeA = TomSqlPasskeyChallengeStore(datasource);
      final nodeB = TomSqlPasskeyChallengeStore(datasource);
      final later = tomNow().add(const Duration(minutes: 5));
      await nodeA.issue('pk-1', later);
      expect(await nodeB.spend('pk-1'), isTrue);
      expect(await nodeA.spend('pk-1'), isFalse, reason: 'spent');
      expect(await nodeA.spend('never'), isFalse);
      await nodeA.issue('pk-2', tomNow().subtract(const Duration(seconds: 1)));
      expect(await nodeB.spend('pk-2'), isFalse, reason: 'lapsed');
      expect(await nodeB.expire(), 1);
    });

    test(
      'PCD-2: two answers racing on one challenge: exactly one spends it',
      () async {
        final later = tomNow().add(const Duration(minutes: 5));
        await TomSqlPasskeyChallengeStore(datasource).issue('pk-race', later);
        final results = await Future.wait([
          for (var node = 0; node < 4; node++)
            TomSqlPasskeyChallengeStore(datasource).spend('pk-race'),
        ]);
        expect(results.where((spent) => spent), hasLength(1));
      },
    );

    test('PCD-3: passkey challenges and device-key challenges share the table '
        'without meeting', () async {
      final later = tomNow().add(const Duration(minutes: 5));
      await TomSqlKeyChallengeStore(datasource).issue('same', 'phone-1', later);
      await TomSqlPasskeyChallengeStore(datasource).issue('same', later);
      expect(
        await TomSqlPasskeyChallengeStore(datasource).spend('same'),
        isTrue,
      );
      expect(
        await TomSqlKeyChallengeStore(datasource).spend('same', 'phone-1'),
        isTrue,
      );
    });
  }, skip: skipReason);

  group('TomSqlTwoFactorAttemptStore', () {
    setUp(() async => TomSqlTwoFactorAttemptStore(datasource).deleteAll());

    Tom2FAAttempt attempt(String fingerprint, DateTime notAfter) =>
        Tom2FAAttempt(
          fingerprint: fingerprint,
          username: 'alice',
          challengeType: 'totp',
          notAfter: notAfter,
        );

    test('TFD-1: a token answered through one node is refused through '
        'another; another token is not', () async {
      final nodeA = TomSqlTwoFactorAttemptStore(datasource);
      final nodeB = TomSqlTwoFactorAttemptStore(datasource);
      final later = tomNow().add(const Duration(minutes: 5));
      expect(await nodeA.spend(attempt('fp-1', later)), isTrue);
      expect(await nodeB.spend(attempt('fp-1', later)), isFalse);
      expect(await nodeA.spend(attempt('fp-1', later)), isFalse);
      expect(await nodeB.spend(attempt('fp-2', later)), isTrue);
    });

    test(
      'TFD-2: four nodes answering one token at once: exactly one wins',
      () async {
        final later = tomNow().add(const Duration(minutes: 5));
        for (var round = 0; round < 5; round++) {
          final results = await Future.wait([
            for (var node = 0; node < 4; node++)
              TomSqlTwoFactorAttemptStore(
                datasource,
              ).spend(attempt('race-$round', later)),
          ]);
          expect(results.where((won) => won), hasLength(1), reason: '$results');
        }
      },
    );

    test('TFD-3: a record whose challenge lapsed refuses nothing and is '
        'swept', () async {
      final store = TomSqlTwoFactorAttemptStore(datasource);
      final lapsed = tomNow().subtract(const Duration(seconds: 1));
      expect(await store.spend(attempt('fp-old', lapsed)), isTrue);
      final later = tomNow().add(const Duration(minutes: 5));
      expect(await store.spend(attempt('fp-old', later)), isTrue);
      expect(await store.spend(attempt('fp-old', later)), isFalse);
      expect(await store.spend(attempt('fp-gone', lapsed)), isTrue);
      expect(await store.expire(), 1);
    });
  }, skip: skipReason);

  group('TomSqlTwoFactorSendLimiter', () {
    setUp(() async => TomSqlTwoFactorSendLimiter(datasource).deleteAll());

    Tom2FASend send(String destination) => Tom2FASend(
      channel: 'sms',
      destination: destination,
      baseInterval: const Duration(seconds: 30),
      maxInterval: const Duration(minutes: 10),
    );

    test('TFS-1: a send through one node paces the next through another, '
        'the interval doubling; another destination is free', () async {
      var now = DateTime.utc(2030, 1, 1, 12);
      DateTime clock() => now;
      final nodeA = TomSqlTwoFactorSendLimiter(datasource, clock: clock);
      final nodeB = TomSqlTwoFactorSendLimiter(datasource, clock: clock);
      expect(await nodeA.claim(send('+49 170 1')), isNull);
      expect(
        await nodeB.claim(send(' +49 170 1 ')),
        const Duration(seconds: 30),
        reason: 'the destination is trimmed, as the memory limiter keys it',
      );
      now = now.add(const Duration(seconds: 30));
      expect(await nodeB.claim(send('+49 170 1')), isNull);
      now = now.add(const Duration(seconds: 30));
      expect(await nodeA.claim(send('+49 170 1')), const Duration(seconds: 30));
      now = now.add(const Duration(seconds: 30));
      expect(await nodeA.claim(send('+49 170 1')), isNull);
      expect(await nodeB.claim(send('+49 170 2')), isNull);
    });

    test('TFS-2: four nodes sending to one destination at once: exactly one '
        'is let through', () async {
      final results = await Future.wait([
        for (var node = 0; node < 4; node++)
          TomSqlTwoFactorSendLimiter(datasource).claim(send('+49 170 3')),
      ]);
      expect(
        results.where((wait) => wait == null),
        hasLength(1),
        reason: '$results',
      );
      expect(
        results.whereType<Duration>().every((wait) => wait > Duration.zero),
        isTrue,
      );
    });

    test('TFS-3: a lapsed run starts again; reset forgets a run; the key is '
        'a digest, not the destination', () async {
      var now = DateTime.utc(2030, 1, 1, 12);
      final limiter = TomSqlTwoFactorSendLimiter(datasource, clock: () => now);
      expect(await limiter.claim(send('alice@example.com')), isNull);
      now = now.add(const Duration(seconds: 30));
      expect(await limiter.claim(send('alice@example.com')), isNull);
      now = now.add(const Duration(minutes: 21));
      expect(await limiter.claim(send('alice@example.com')), isNull);
      expect(
        await limiter.claim(send('alice@example.com')),
        const Duration(seconds: 30),
        reason: 'the lapsed run started again at one send',
      );
      await limiter.reset('sms', 'ALICE@example.com');
      expect(await limiter.claim(send('alice@example.com')), isNull);
      expect(
        TomSqlTwoFactorSendLimiter.runKeyOf('sms', ' Alice@Example.com '),
        TomSqlTwoFactorSendLimiter.runKeyOf('sms', 'alice@example.com'),
      );
      expect(
        TomSqlTwoFactorSendLimiter.runKeyOf('sms', 'alice@example.com'),
        matches(RegExp(r'^[0-9a-f]{64}$')),
      );
    });
  }, skip: skipReason);

  group('TomSqlWorkloadReplayGuard', () {
    setUp(() async => TomSqlWorkloadReplayGuard(datasource).deleteAll());

    test('WRG-1: a proof accepted through one node is refused through '
        'another; another proof is not', () async {
      final nodeA = TomSqlWorkloadReplayGuard(datasource);
      final nodeB = TomSqlWorkloadReplayGuard(datasource);
      final later = tomNow().add(const Duration(minutes: 10));
      expect(await nodeA.claim('aws:sig-1', later), isTrue);
      expect(await nodeB.claim('aws:sig-1', later), isFalse);
      expect(await nodeA.claim('aws:sig-1', later), isFalse);
      expect(await nodeB.claim('aws:sig-2', later), isTrue);
    });

    test(
      'WRG-2: four nodes presenting one proof at once: exactly one accepts it',
      () async {
        final later = tomNow().add(const Duration(minutes: 10));
        for (var round = 0; round < 5; round++) {
          final results = await Future.wait([
            for (var node = 0; node < 4; node++)
              TomSqlWorkloadReplayGuard(
                datasource,
              ).claim('aws:race-$round', later),
          ]);
          expect(results.where((won) => won), hasLength(1), reason: '$results');
        }
      },
    );

    test('WRG-3: a record that lapsed refuses nothing and is swept', () async {
      var now = DateTime.utc(2030, 1, 1, 12);
      final guard = TomSqlWorkloadReplayGuard(datasource, clock: () => now);
      final notAfter = now.add(const Duration(minutes: 10));
      expect(await guard.claim('aws:old', notAfter), isTrue);
      expect(await guard.claim('aws:gone', notAfter), isTrue);
      now = notAfter;
      final next = now.add(const Duration(minutes: 10));
      expect(await guard.claim('aws:old', next), isTrue);
      expect(await guard.claim('aws:old', next), isFalse);
      expect(await guard.expire(), 1, reason: 'aws:gone lapsed');
    });

    test(
      'WRG-4: an AWS signed request one node accepted is refused by '
      'another node whose verifier is built with the resolved guard',
      () async {
        TomBean.resetBeanContext();
        TomBean.withType<TomWorkloadReplayGuard>(
          TomSqlWorkloadReplayGuard(datasource),
        );
        final now = tomNow();
        final sts = Uri.parse('https://sts.eu-central-1.amazonaws.com/');
        var stsCalls = 0;
        final fakeSts = MockClient((request) async {
          stsCalls++;
          return http.Response(
            '<GetCallerIdentityResponse><GetCallerIdentityResult>'
            '<Arn>arn:aws:sts::123456789012:assumed-role/app/i-0abc</Arn>'
            '<UserId>AROADEMO:i-0abc</UserId><Account>123456789012</Account>'
            '</GetCallerIdentityResult></GetCallerIdentityResponse>',
            200,
          );
        });
        TomAwsCallerIdentityVerifier node() => TomAwsCallerIdentityVerifier(
          serverId: 'app.example',
          regions: {'eu-central-1'},
          endpoints: {sts},
          replayGuard: TomWorkloadReplayGuards.resolve(),
          httpClient: fakeSts,
          clock: () => now,
        );
        final proof = TomAwsIdentityProof.create(
          credentials: const TomAwsCredentials(
            accessKeyId: 'AKIADEMOCALLER',
            secretAccessKey: 'demo-caller-secret',
          ),
          serverId: 'app.example',
          region: 'eu-central-1',
          endpoint: sts,
          now: now,
        );
        final nodeA = node();
        final nodeB = node();
        expect((await nodeA.verify(proof)).account, '123456789012');
        await expectLater(
          nodeB.verify(proof),
          throwsA(
            isA<TomWorkloadIdentityException>().having(
              (e) => e.reason,
              'reason',
              'replayed',
            ),
          ),
        );
        expect(stsCalls, 1, reason: 'the replay is refused before STS sees it');
        TomBean.resetBeanContext();
        expect(
          TomWorkloadReplayGuards.resolve(),
          same(TomWorkloadReplayGuards.shared),
          reason: 'without an installed guard, the process-wide one',
        );
      },
    );
  }, skip: skipReason);

  test(
    'SAS-1: install puts the six shared stores behind their seams',
    () async {
      TomBean.resetBeanContext();
      TomSqlAuthenticationStores.install(datasource);
      expect(TomTotpStepStore.resolve(), isA<TomSqlTotpStepStore>());
      expect(
        TomPasskeyChallengeStore.resolve(),
        isA<TomSqlPasskeyChallengeStore>(),
      );
      expect(TomKeyChallengeStore.resolve(), isA<TomSqlKeyChallengeStore>());
      expect(Tom2FAAttemptStore.resolve(), isA<TomSqlTwoFactorAttemptStore>());
      expect(Tom2FASendLimiter.resolve(), isA<TomSqlTwoFactorSendLimiter>());
      expect(
        TomWorkloadReplayGuards.resolve(),
        isA<TomSqlWorkloadReplayGuard>(),
      );
      TomBean.resetBeanContext();
    },
    skip: skipReason,
  );
}
