/// The shared device-key challenge store against the database the DB suites
/// run against: a challenge issued by one node spent on another, once and only
/// for its key; a nonce claimed once across nodes and again after it lapsed;
/// and a sign-in through it.
///
/// The whole file is `@Tags(['db'])` and skips itself when no database is
/// reachable; `testkit :test --profile db` starts one.
@Tags(['db'])
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/jwt_test_keys.dart';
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
    installTestJwtConfiguration();
    datasource = (await TestDatabase.register()).datasource;
    await datasource.executeCommand(
      'DROP TABLE IF EXISTS $defaultKeyChallengeTable',
    );
  });

  tearDownAll(() async {
    if (!reachable) return;
    TomBean.resetBeanContext();
    await TestDatabase.reset();
  });

  group('TomSqlKeyChallengeStore', () {
    setUp(() async => TomSqlKeyChallengeStore(datasource).deleteAll());

    test('KCD-1: a challenge issued by one node is spent once on another, '
        'and only for its key', () async {
      final nodeA = TomSqlKeyChallengeStore(datasource);
      final nodeB = TomSqlKeyChallengeStore(datasource);
      final later = tomNow().add(const Duration(minutes: 2));
      await nodeA.issue('c1', 'phone-1', later);
      expect(await nodeB.spend('c1', 'laptop-1'), isFalse, reason: 'foreign');
      expect(await nodeB.spend('c1', 'phone-1'), isTrue);
      expect(await nodeA.spend('c1', 'phone-1'), isFalse, reason: 'used');
      expect(await nodeA.spend('never', 'phone-1'), isFalse);

      await nodeA.issue('c2', 'phone-1', tomNow());
      expect(await nodeB.spend('c2', 'phone-1'), isFalse, reason: 'lapsed');
    });

    test(
      'KCD-2: a nonce is new once across nodes, and again once lapsed',
      () async {
        final nodeA = TomSqlKeyChallengeStore(datasource);
        final nodeB = TomSqlKeyChallengeStore(datasource);
        final later = tomNow().add(const Duration(minutes: 5));
        expect(await nodeA.claimNonce('n1', 'phone-1', later), isTrue);
        expect(await nodeB.claimNonce('n1', 'phone-1', later), isFalse);
        expect(
          await nodeB.claimNonce('n1', 'laptop-1', later),
          isTrue,
          reason: 'nonces are per key',
        );
        expect(
          await nodeA.claimNonce('n2', 'phone-1', tomNow()),
          isTrue,
          reason: 'held until now: lapsed at once',
        );
        expect(await nodeB.claimNonce('n2', 'phone-1', later), isTrue);
        expect(await nodeA.claimNonce('n2', 'phone-1', later), isFalse);
        expect(await nodeA.expire(), 0, reason: 'nothing lapsed yet');
      },
    );

    test('KCD-3: a device signs in through the shared store', () async {
      TomBean.withType<TomKeyChallengeStore>(
        TomSqlKeyChallengeStore(datasource),
      );
      addTearDown(TomBean.resetBeanContext);
      final seed = TomEd25519Signature.generateSeed();
      final directory = TomMemoryDeviceKeyDirectory()
        ..add(
          TomDeviceKey(
            keyId: 'phone-1',
            publicKey: TomEd25519Signature.publicKeyOf(seed),
            algorithm: TomSignatures.ed25519,
            principal: TomPrincipal(
              authenticated: true,
              context: {},
              user: TomUser(id: '1', username: 'device-1', attributes: {}),
              aci: TomAccessControlInformation(roles: const ['device']),
            ),
          ),
        );
      final challenge = await TomKeyChallengeAuthentication.beginChallenge(
        'phone-1',
      );
      final credential = TomKeyChallengeCredential(
        keyId: 'phone-1',
        challenge: challenge.challenge,
        signature: base64Url.encode(
          TomEd25519Signature.sign(seed, challenge.message),
        ),
      );
      final key = await TomKeyChallengeAuthentication.verify(
        credential,
        directory,
      );
      expect(key.principal.username, 'device-1');
      await expectLater(
        TomKeyChallengeAuthentication.verify(credential, directory),
        throwsA(
          isA<TomLoginException>().having(
            (e) => e.key,
            'key',
            'login.error.device-key.invalid',
          ),
        ),
        reason: 'spent in the table',
      );
    });
  }, skip: skipReason);
}
