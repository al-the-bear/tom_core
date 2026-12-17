/// Sign-in by workload identity: the rules policy maps verified identities
/// to principals and tenants; the provider verifies, admits and caches until
/// the verification lapses (never a single-use proof); it authenticates
/// requests under `Authorization: Workload <platform> <proof>` and signs
/// workloads in through `TomAuthenticationServer.authenticateWorkloadIdentity`
/// — and refuses a proof that does not verify, an identity the policy does
/// not admit, and answers an unreachable platform as unavailable.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' as pc;
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/jwt_test_keys.dart';

/// A verifier answering what the test put under each proof.
class _FakeVerifier extends TomWorkloadIdentityVerifier {
  _FakeVerifier(this.platform);

  @override
  final String platform;

  final Map<String, Object> answers = {};
  int calls = 0;

  @override
  Future<TomWorkloadIdentity> verify(String proof) async {
    calls++;
    final answer = answers[proof];
    if (answer is TomWorkloadIdentity) return answer;
    if (answer is TomWorkloadIdentityException) throw answer;
    throw TomWorkloadIdentityException.refused(
      platform,
      'signature',
      'unknown proof',
    );
  }
}

TomAuthenticationMessage _message(String password) => TomAuthenticationMessage()
  ..client = 'workload'
  ..userName = ''
  ..password = password
  ..organization = 'acme'
  ..application = 'console'
  ..process = 'login'
  ..clientLanguage = 'en'
  ..clientCountry = 'US'
  ..clientTimezone = 'UTC';

Matcher _loginError(String key) =>
    isA<TomLoginException>().having((e) => e.key, 'key', key);

void main() {
  setUpAll(installTestJwtConfiguration);

  var now = DateTime.utc(2026, 12, 17, 10);
  DateTime clock() => now;

  late _FakeVerifier aws;
  late _FakeVerifier k8s;

  TomWorkloadIdentity awsIdentity({
    String account = '123456789012',
    bool singleUse = false,
    Duration validFor = const Duration(minutes: 30),
  }) => TomWorkloadIdentity(
    platform: TomWorkloadPlatform.aws,
    account: account,
    principal: 'arn:aws:sts::$account:assumed-role/tsm-gateway/i-0abc',
    expiresAt: now.add(validFor),
    singleUse: singleUse,
    attributes: const {'roleName': 'tsm-gateway'},
  );

  const rules = TomWorkloadIdentityRules([
    TomWorkloadIdentityRule(
      platform: TomWorkloadPlatform.aws,
      account: '123456789012',
      principal: 'arn:aws:sts::123456789012:assumed-role/tsm-*',
      attributes: {'roleName': 'tsm-gateway'},
      username: 'gateway@{account}',
      roles: ['gateway'],
      tenant: 'acme',
    ),
    TomWorkloadIdentityRule(
      platform: TomWorkloadPlatform.kubernetes,
      account: 'tsm',
      username: '{attribute:serviceAccount}',
      roles: ['workload'],
      tenant: 'globex',
    ),
  ]);

  TomWorkloadIdentityAuthentication provider({
    Duration maxCacheFor = const Duration(minutes: 15),
    int maxCacheEntries = 10000,
  }) => TomWorkloadIdentityAuthentication(
    verifiers: [aws, k8s],
    policy: rules,
    maxCacheFor: maxCacheFor,
    maxCacheEntries: maxCacheEntries,
    clock: clock,
  );

  TomWorkloadIdentityCredential awsProof(String proof) =>
      TomWorkloadIdentityCredential(
        platform: TomWorkloadPlatform.aws,
        proof: proof,
      );

  setUp(() {
    now = DateTime.utc(2026, 12, 17, 10);
    aws = _FakeVerifier(TomWorkloadPlatform.aws);
    k8s = _FakeVerifier(TomWorkloadPlatform.kubernetes);
  });

  group('the rules policy', () {
    test(
      'WS-01: maps by platform, account, principal and attributes',
      () async {
        final admission = await rules.admit(awsIdentity());
        expect(admission, isNotNull);
        final principal = admission!.tenantedPrincipal;
        expect(principal.username, 'gateway@123456789012');
        expect(principal.authenticated, isTrue);
        expect(principal.aci.roles, ['gateway']);
        expect(principal.tenant, 'acme');
        expect(principal.user.attributes['workloadPlatform'], 'aws');

        final pod = await rules.admit(
          TomWorkloadIdentity(
            platform: TomWorkloadPlatform.kubernetes,
            account: 'tsm',
            principal: 'system:serviceaccount:tsm:vault',
            expiresAt: now.add(const Duration(minutes: 5)),
            attributes: const {'serviceAccount': 'vault'},
          ),
        );
        expect(pod!.tenantedPrincipal.username, 'vault');
        expect(pod.tenant, 'globex');
      },
    );

    test(
      'WS-01: another account, principal or attribute is not admitted',
      () async {
        expect(await rules.admit(awsIdentity(account: '999999999999')), isNull);
        expect(
          await rules.admit(
            TomWorkloadIdentity(
              platform: TomWorkloadPlatform.aws,
              account: '123456789012',
              principal: 'arn:aws:iam::123456789012:user/alice',
              expiresAt: now,
            ),
          ),
          isNull,
        );
        expect(
          await rules.admit(
            TomWorkloadIdentity(
              platform: TomWorkloadPlatform.aws,
              account: '123456789012',
              principal: 'arn:aws:sts::123456789012:assumed-role/tsm-x/s',
              expiresAt: now,
              attributes: const {'roleName': 'tsm-x'},
            ),
          ),
          isNull,
        );
        expect(
          const TomWorkloadIdentityRule(
            platform: 'aws',
          ).usernameOf(awsIdentity()),
          'aws:123456789012:arn:aws:sts::123456789012:assumed-role/tsm-gateway/i-0abc',
          reason: 'the identity\'s key by default',
        );
      },
    );
  });

  group('the provider', () {
    test('WS-02: admits and caches until the verification lapses', () async {
      aws.answers['p1'] = awsIdentity(validFor: const Duration(minutes: 3));
      final p = provider();
      final first = await p.admit(awsProof('p1'));
      expect(
        first.admission.tenantedPrincipal.username,
        'gateway@123456789012',
      );
      await p.admit(awsProof('p1'));
      expect(aws.calls, 1, reason: 'the second answered from the cache');
      expect(p.cacheSize, 1);
      now = now.add(const Duration(minutes: 3));
      await p.admit(awsProof('p1'));
      expect(aws.calls, 2, reason: 'the identity\'s expiry ended the entry');
    });

    test(
      'WS-02: caches at most maxCacheFor, at most maxCacheEntries',
      () async {
        aws.answers['p1'] = awsIdentity(validFor: const Duration(hours: 1));
        aws.answers['p2'] = awsIdentity(validFor: const Duration(hours: 1));
        final p = provider(
          maxCacheFor: const Duration(minutes: 1),
          maxCacheEntries: 1,
        );
        await p.admit(awsProof('p1'));
        await p.admit(awsProof('p2'));
        expect(p.cacheSize, 1);
        await p.admit(awsProof('p2'));
        expect(aws.calls, 2);
        now = now.add(const Duration(minutes: 1));
        await p.admit(awsProof('p2'));
        expect(aws.calls, 3);
      },
    );

    test('WS-02: a single-use proof is verified every time', () async {
      aws.answers['signed'] = awsIdentity(singleUse: true);
      final p = provider();
      await p.admit(awsProof('signed'));
      await p.admit(awsProof('signed'));
      expect(aws.calls, 2);
      expect(p.cacheSize, 0);
    });

    test('WS-02: refusals', () async {
      final p = provider();
      await expectLater(
        p.admit(awsProof('forged')),
        throwsA(_loginError('login.error.workload-identity.invalid')),
      );
      aws.answers['other'] = awsIdentity(account: '999999999999');
      await expectLater(
        p.admit(awsProof('other')),
        throwsA(_loginError('login.error.workload-identity.invalid')),
      );
      aws.answers['down'] = TomWorkloadIdentityException.unavailable(
        'aws',
        'STS cannot be reached.',
      );
      await expectLater(
        p.admit(awsProof('down')),
        throwsA(
          isA<TomLoginException>()
              .having(
                (e) => e.key,
                'key',
                'login.error.workload-identity.unavailable',
              )
              .having((e) => e.reason, 'reason', TomLoginFailure.providerError),
        ),
      );
      await expectLater(
        p.admit(
          const TomWorkloadIdentityCredential(platform: 'gcp', proof: 'x'),
        ),
        throwsA(_loginError('login.error.workload-identity.invalid')),
      );
      expect(p.cacheSize, 0, reason: 'refusals are not cached');
    });
  });

  group('requests', () {
    Request request(String? authorization) => Request(
      'GET',
      Uri.parse('http://localhost/x'),
      headers: {'authorization': ?authorization},
    );
    Future<TomRequestAuthentication?> ask(String? authorization) {
      final r = request(authorization);
      return provider().authenticate(r, TomRequestBody(r));
    }

    test(
      'WS-03: a Workload authorization runs as the admitted principal',
      () async {
        aws.answers['p1'] = awsIdentity();
        final result = await ask('Workload aws p1');
        expect(result, isA<TomRequestAuthenticated>());
        final principal = (result! as TomRequestAuthenticated).principal;
        expect(principal.username, 'gateway@123456789012');
        expect(principal.tenant, 'acme');
        expect(provider().readsAuthorizationScheme('workload'), isTrue);
      },
    );

    test(
      'WS-03: refused 401, unavailable 503, other schemes untouched',
      () async {
        final refused = await ask('Workload aws forged');
        expect((refused! as TomRequestAuthenticationRefused).status, 401);
        expect(
          (refused as TomRequestAuthenticationRefused).headers,
          containsPair('www-authenticate', 'Workload'),
        );
        aws.answers['down'] = TomWorkloadIdentityException.unavailable(
          'aws',
          'down',
        );
        expect(
          ((await ask('Workload aws down'))! as TomRequestAuthenticationRefused)
              .status,
          503,
        );
        expect(
          ((await ask('Workload aws'))! as TomRequestAuthenticationRefused)
              .errorKey,
          'login.error.workload-identity.invalid',
        );
        expect(await ask('Bearer abc'), isNull);
        expect(await ask(null), isNull);
      },
    );
  });

  group('sign-in', () {
    final server = TomAuthenticationServer();
    late TomAuthenticationService saved;
    late bool savedProtection;

    setUp(() {
      saved = TomAuthenticationServer.globalSettingUserAuthenticationService;
      savedProtection = TomResourceKeyProtection.globalSettingProtectionDefault;
      TomResourceKeyProtection.globalSettingProtectionDefault = false;
      TomAuthenticationServer.globalSettingUserAuthenticationService =
          TomWorkloadIdentityAuthenticationService(authentication: provider());
    });

    tearDown(() {
      TomAuthenticationServer.globalSettingUserAuthenticationService = saved;
      TomResourceKeyProtection.globalSettingProtectionDefault = savedProtection;
    });

    test(
      'WS-04: a workload signs in and receives its tenant\'s tokens',
      () async {
        aws.answers['p1'] = awsIdentity();
        final result = await server.authenticateWorkloadIdentity(
          _message(awsProof('p1').toSubmission()),
        );
        expect(result.error, isEmpty);
        expect(result.requires2FA, isFalse);
        final principal =
            TomBearerAuthentication.convertTokenPayloadToPrincipal(
              TomClientJwtToken(result.authorizationToken),
            );
        expect(principal.username, 'gateway@123456789012');
        expect(
          TomClientJwtToken(result.authenticationToken).payload?['tenant'],
          'acme',
        );
      },
    );

    test('WS-04: without a delegate other credentials are refused', () async {
      await expectLater(
        TomWorkloadIdentityAuthenticationService(
          authentication: provider(),
        ).authenticateUser(
          TomAuthenticationData(
            username: 'alice',
            key: 'a password',
            organization: 'acme',
            application: 'console',
            process: 'login',
            language: 'en',
            country: 'US',
            timezone: 'UTC',
            client: 'web',
          ),
        ),
        throwsA(
          _loginError('login.error.workload-identity.credential-not-supported'),
        ),
      );
    });

    test('WS-04: a refused proof and a malformed submission fail', () async {
      final refused = await server.authenticateWorkloadIdentity(
        _message(awsProof('forged').toSubmission()),
      );
      expect(refused.error, isNotEmpty);
      expect(refused.authorizationToken, isEmpty);
      final malformed = await server.authenticateWorkloadIdentity(
        _message('{"platform": "aws"}'),
      );
      expect(malformed.error, isNotEmpty);
      expect(
        TomWorkloadIdentityCredential.fromSubmission(
          awsProof('p').toSubmission(),
        )?.proof,
        'p',
      );
    });
  });

  group('with a real verifier', () {
    // A Kubernetes cluster's ES256 key, its key set fixed.
    final random = pc.FortunaRandom()
      ..seed(
        pc.KeyParameter(
          Uint8List.fromList([
            for (var i = 0; i < 32; i++) Random(3).nextInt(256),
          ]),
        ),
      );
    final domain = pc.ECDomainParameters('prime256v1');
    final pair =
        (pc.ECKeyGenerator()..init(
              pc.ParametersWithRandom(
                pc.ECKeyGeneratorParameters(domain),
                random,
              ),
            ))
            .generateKeyPair();
    String b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
    List<int> fixed(BigInt v) {
      final hex = v.toRadixString(16).padLeft(64, '0');
      return [
        for (var i = 0; i < 64; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
      ];
    }

    String sign(Map<String, Object?> claims) {
      final input =
          '${b64(utf8.encode('{"alg":"ES256","kid":"c1"}'))}.'
          '${b64(utf8.encode(jsonEncode(claims)))}';
      final signer = pc.ECDSASigner(pc.SHA256Digest())
        ..init(
          true,
          pc.ParametersWithRandom(
            pc.PrivateKeyParameter<pc.ECPrivateKey>(pair.privateKey),
            random,
          ),
        );
      final s =
          signer.generateSignature(Uint8List.fromList(utf8.encode(input)))
              as pc.ECSignature;
      return '$input.${b64([...fixed(s.r), ...fixed(s.s)])}';
    }

    Map<String, Object?> claims({String aud = 'tsm', int minutes = 10}) => {
      'iss': 'https://cluster.example',
      'aud': [aud],
      'sub': 'system:serviceaccount:tsm:vault',
      'iat': now.millisecondsSinceEpoch ~/ 1000,
      'exp': now.add(Duration(minutes: minutes)).millisecondsSinceEpoch ~/ 1000,
      'kubernetes.io': {
        'namespace': 'tsm',
        'serviceaccount': {'name': 'vault', 'uid': 'u'},
        'pod': {'name': 'vault-0', 'uid': 'p'},
      },
    };

    test(
      'WS-05: valid, expired and foreign tokens through the provider',
      () async {
        final p = TomWorkloadIdentityAuthentication(
          verifiers: [
            TomKubernetesTokenVerifier(
              issuer: 'https://cluster.example',
              audiences: {'tsm'},
              keys: TomJsonWebKeySet.fixed([
                {
                  'kty': 'EC',
                  'crv': 'P-256',
                  'kid': 'c1',
                  'x': b64(fixed(pair.publicKey.Q!.x!.toBigInteger()!)),
                  'y': b64(fixed(pair.publicKey.Q!.y!.toBigInteger()!)),
                },
              ]),
              clock: clock,
            ),
          ],
          policy: rules,
          clock: clock,
        );
        TomWorkloadIdentityCredential pod(String token) =>
            TomWorkloadIdentityCredential(
              platform: TomWorkloadPlatform.kubernetes,
              proof: token,
            );
        final admitted = await p.admit(pod(sign(claims())));
        expect(admitted.admission.tenantedPrincipal.username, 'vault');
        expect(admitted.identity.attributes['pod'], 'vault-0');
        final expired = sign(claims(minutes: 1));
        now = now.add(const Duration(minutes: 3));
        await expectLater(
          p.admit(pod(expired)),
          throwsA(_loginError('login.error.workload-identity.invalid')),
        );
        await expectLater(
          p.admit(pod(sign(claims(aud: 'other')))),
          throwsA(_loginError('login.error.workload-identity.invalid')),
        );
      },
    );
  });
}
