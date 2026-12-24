// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Workload identity verification against fakes — a key-set server, an STS
/// that checks Signature Version 4 with the caller's secret, a TokenReview
/// API — and recorded PKCS#7 signatures (openssl, `test/fixtures/aws_iid`):
/// valid proofs pass; another audience, issuer, account or namespace is
/// refused; expired and replayed proofs are refused; keys rotate.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' as pc;
import 'package:test/test.dart';
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';

// -----------------------------------------------------------------------------
// Test keys and tokens
// -----------------------------------------------------------------------------

final _random = () {
  final r = pc.FortunaRandom();
  final seed = Random(7);
  r.seed(
    pc.KeyParameter(
      Uint8List.fromList([for (var i = 0; i < 32; i++) seed.nextInt(256)]),
    ),
  );
  return r;
}();

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

Uint8List _bytesOf(BigInt value, [int? length]) {
  final hex = value.toRadixString(16);
  final even = hex.length.isOdd ? '0$hex' : hex;
  final bytes = [
    for (var i = 0; i < even.length; i += 2)
      int.parse(even.substring(i, i + 2), radix: 16),
  ];
  if (length == null || bytes.length >= length)
    return Uint8List.fromList(bytes);
  return Uint8List.fromList([
    ...List.filled(length - bytes.length, 0),
    ...bytes,
  ]);
}

class _RsaKey {
  _RsaKey(this.kid) {
    final generator = pc.RSAKeyGenerator()
      ..init(
        pc.ParametersWithRandom(
          pc.RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 64),
          _random,
        ),
      );
    final pair = generator.generateKeyPair();
    public = pair.publicKey;
    private = pair.privateKey;
  }

  final String kid;
  late final pc.RSAPublicKey public;
  late final pc.RSAPrivateKey private;

  Map<String, Object?> get jwk => {
    'kty': 'RSA',
    'kid': kid,
    'use': 'sig',
    'alg': 'RS256',
    'n': _b64(_bytesOf(public.modulus!)),
    'e': _b64(_bytesOf(public.exponent!)),
  };

  String sign(Map<String, Object?> claims, {String? kid}) {
    final input =
        '${_b64(utf8.encode(jsonEncode({'alg': 'RS256', 'typ': 'JWT', 'kid': kid ?? this.kid})))}'
        '.${_b64(utf8.encode(jsonEncode(claims)))}';
    final signer = pc.RSASigner(pc.SHA256Digest(), '0609608648016503040201')
      ..init(true, pc.PrivateKeyParameter<pc.RSAPrivateKey>(private));
    final sig = signer.generateSignature(
      Uint8List.fromList(utf8.encode(input)),
    );
    return '$input.${_b64(sig.bytes)}';
  }
}

class _EcKey {
  _EcKey(this.kid) {
    final domain = pc.ECDomainParameters('prime256v1');
    final generator = pc.ECKeyGenerator()
      ..init(
        pc.ParametersWithRandom(pc.ECKeyGeneratorParameters(domain), _random),
      );
    final pair = generator.generateKeyPair();
    public = pair.publicKey;
    private = pair.privateKey;
  }

  final String kid;
  late final pc.ECPublicKey public;
  late final pc.ECPrivateKey private;

  Map<String, Object?> get jwk => {
    'kty': 'EC',
    'crv': 'P-256',
    'kid': kid,
    'x': _b64(_bytesOf(public.Q!.x!.toBigInteger()!, 32)),
    'y': _b64(_bytesOf(public.Q!.y!.toBigInteger()!, 32)),
  };

  String sign(Map<String, Object?> claims) {
    final input =
        '${_b64(utf8.encode(jsonEncode({'alg': 'ES256', 'kid': kid})))}'
        '.${_b64(utf8.encode(jsonEncode(claims)))}';
    final signer = pc.ECDSASigner(pc.SHA256Digest())
      ..init(
        true,
        pc.ParametersWithRandom(
          pc.PrivateKeyParameter<pc.ECPrivateKey>(private),
          _random,
        ),
      );
    final sig =
        signer.generateSignature(Uint8List.fromList(utf8.encode(input)))
            as pc.ECSignature;
    return '$input.${_b64([..._bytesOf(sig.r, 32), ..._bytesOf(sig.s, 32)])}';
  }
}

int _seconds(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

Matcher _refusedFor(String reason) => isA<TomWorkloadIdentityException>()
    .having((e) => e.reason, 'reason', reason)
    .having((e) => e.isTransient, 'isTransient', false);

// -----------------------------------------------------------------------------

void main() {
  var now = DateTime.utc(2026, 12, 17, 10);
  DateTime clock() => now;

  late _RsaKey rsa;
  late _RsaKey rotated;
  late _EcKey ec;
  late HttpServer server;
  late Uri base;
  var jwks = <Map<String, Object?>>[];
  var keySetFetches = 0;
  // The fake STS: the callers' secrets by access key id.
  final secrets = {'AKIADEMOCALLER': 'demo-caller-secret'};
  var stsStatus = 200;
  var stsCalls = 0;
  // The fake TokenReview API's answer per token.
  final reviews = <String, Map<String, Object?>>{};
  String? reviewBearer;

  setUpAll(() {
    rsa = _RsaKey('key-1');
    rotated = _RsaKey('key-2');
    ec = _EcKey('ec-1');
  });

  setUp(() async {
    now = DateTime.utc(2026, 12, 17, 10);
    jwks = [rsa.jwk, ec.jwk];
    keySetFetches = 0;
    stsStatus = 200;
    stsCalls = 0;
    reviews.clear();
    reviewBearer = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://127.0.0.1:${server.port}');
    server.listen((request) async {
      final r = request.response;
      final path = request.uri.path;
      final body = await utf8.decodeStream(request);
      if (path == '/cluster/.well-known/openid-configuration') {
        r.write(jsonEncode({'jwks_uri': '$base/cluster/openid/v1/jwks'}));
      } else if (path == '/jwks' || path == '/cluster/openid/v1/jwks') {
        keySetFetches++;
        r.write(jsonEncode({'keys': jwks}));
      } else if (path == '/sts/') {
        stsCalls++;
        final answer = stsStatus == 200
            ? _sts(request, body, secrets, base)
            : null;
        r.statusCode = stsStatus != 200
            ? stsStatus
            : answer == null
            ? 403
            : 200;
        if (answer != null) {
          r.write(answer);
        } else if (r.statusCode == 403) {
          r.write(
            '<ErrorResponse><Error><Code>SignatureDoesNotMatch</Code>'
            '<Message>The request signature we calculated does not match'
            '</Message></Error></ErrorResponse>',
          );
        }
      } else if (path == '/apis/authentication.k8s.io/v1/tokenreviews') {
        reviewBearer = request.headers.value('authorization');
        final spec = (jsonDecode(body) as Map)['spec'] as Map;
        r.statusCode = 201;
        r.write(
          jsonEncode({
            'kind': 'TokenReview',
            'status':
                reviews[spec['token']] ??
                {'authenticated': false, 'error': 'invalid bearer token'},
          }),
        );
      } else {
        r.statusCode = 404;
      }
      await r.close();
    });
  });

  tearDown(() => server.close(force: true));

  TomJsonWebKeySet keySet() =>
      TomJsonWebKeySet(base.resolve('/jwks'), clock: clock);

  Map<String, Object?> times({Duration lifetime = const Duration(hours: 1)}) =>
      {'iat': _seconds(now), 'exp': _seconds(now.add(lifetime))};

  test('WI-00: the three error keys', () async {
    final verifier = TomAwsCallerIdentityVerifier(
      serverId: 'tsm.example',
      clock: clock,
    );
    await expectLater(
      verifier.verify('%%%'),
      throwsA(
        isA<TomWorkloadIdentityException>().having(
          (e) => e.key,
          'key',
          'cloud_credentials.workload_identity.malformed',
        ),
      ),
    );
    final refused = TomWorkloadIdentityException.refused('aws', 'x', 'm');
    expect(refused.key, 'cloud_credentials.workload_identity.refused');
    expect(refused.isTransient, isFalse);
    final unavailable = TomWorkloadIdentityException.unavailable('aws', 'm');
    expect(unavailable.key, 'cloud_credentials.workload_identity.unavailable');
    expect(unavailable.isTransient, isTrue);
  });

  group('identity tokens', () {
    TomIdentityTokenCheck check(TomJsonWebKeySet keys) => TomIdentityTokenCheck(
      platform: 'test',
      keys: keys,
      issuers: {'https://issuer.example'},
      audiences: {'https://tsm.example'},
      clock: clock,
    );
    final claims = {
      'iss': 'https://issuer.example',
      'aud': 'https://tsm.example',
      'sub': 'w1',
    };

    test('WI-01: RS256 and ES256 tokens verify against the key set', () async {
      final c = check(keySet());
      expect((await c.verify(rsa.sign({...claims, ...times()})))['sub'], 'w1');
      expect((await c.verify(ec.sign({...claims, ...times()})))['sub'], 'w1');
      expect(keySetFetches, 1, reason: 'the key set is cached');
    });

    test(
      'WI-01: a rotated key is fetched once, an unknown one refused',
      () async {
        final keys = keySet();
        final c = check(keys);
        await c.verify(rsa.sign({...claims, ...times()}));
        jwks = [rotated.jwk];
        now = now.add(const Duration(minutes: 1));
        expect(
          (await c.verify(rotated.sign({...claims, ...times()})))['sub'],
          'w1',
        );
        expect(keySetFetches, 2);
        // Within the refetch interval an unknown key costs no fetch.
        await expectLater(
          c.verify(rsa.sign({...claims, ...times()}, kid: 'key-9')),
          throwsA(_refusedFor('key')),
        );
        expect(keySetFetches, 2);
      },
    );

    test('WI-01: a changed claim, another algorithm, a bad token', () async {
      final c = check(keySet());
      final good = rsa.sign({...claims, ...times()});
      final parts = good.split('.');
      final forged =
          '${parts[0]}.${_b64(utf8.encode(jsonEncode({...claims, ...times(), 'sub': 'w2'})))}.${parts[2]}';
      await expectLater(c.verify(forged), throwsA(_refusedFor('signature')));
      final none = '${_b64(utf8.encode('{"alg":"none"}'))}.${parts[1]}.';
      await expectLater(c.verify(none), throwsA(_refusedFor('algorithm')));
      await expectLater(
        c.verify('not-a-jwt'),
        throwsA(
          isA<TomWorkloadIdentityException>().having(
            (e) => e.reason,
            'reason',
            'malformed',
          ),
        ),
      );
    });

    test('WI-01: issuer, audience and times, with the skew', () async {
      final c = check(keySet());
      await expectLater(
        c.verify(rsa.sign({...claims, ...times(), 'iss': 'https://evil'})),
        throwsA(_refusedFor('issuer')),
      );
      await expectLater(
        c.verify(rsa.sign({...claims, ...times(), 'aud': 'https://other'})),
        throwsA(_refusedFor('audience')),
      );
      final token = rsa.sign({...claims, ...times()});
      now = now.add(const Duration(hours: 1, seconds: 30));
      expect((await c.verify(token))['sub'], 'w1', reason: 'within the skew');
      now = now.add(const Duration(seconds: 31));
      await expectLater(c.verify(token), throwsA(_refusedFor('expired')));
      final future = rsa.sign({
        ...claims,
        'iat': _seconds(now.add(const Duration(minutes: 5))),
        'exp': _seconds(now.add(const Duration(hours: 1))),
      });
      await expectLater(
        c.verify(future),
        throwsA(_refusedFor('issued_in_future')),
      );
    });

    test('WI-01: an unreachable key set is transient', () async {
      final c = check(TomJsonWebKeySet(base.resolve('/missing'), clock: clock));
      await expectLater(
        c.verify(rsa.sign({...claims, ...times()})),
        throwsA(
          isA<TomWorkloadIdentityException>().having(
            (e) => e.isTransient,
            'isTransient',
            true,
          ),
        ),
      );
    });
  });

  group('Google', () {
    TomGcpIdentityTokenVerifier verifier({
      Set<String> projects = const {},
      bool requireInstance = false,
    }) => TomGcpIdentityTokenVerifier(
      audiences: {'https://tsm.example'},
      projects: projects,
      requireInstance: requireInstance,
      keys: keySet(),
      clock: clock,
    );
    Map<String, Object?> instanceToken() => {
      'iss': 'https://accounts.google.com',
      'aud': 'https://tsm.example',
      'azp': '1077',
      'sub': '1077',
      'email': '1077-compute@developer.gserviceaccount.com',
      'email_verified': true,
      ...times(),
      'google': {
        'compute_engine': {
          'project_id': 'tsm-prod',
          'project_number': 1077,
          'zone': 'europe-west3-a',
          'instance_id': '4242',
          'instance_name': 'vault-1',
        },
      },
    };

    test('WI-02: an instance token verifies', () async {
      final id = await verifier(
        projects: {'tsm-prod'},
        requireInstance: true,
      ).verify(rsa.sign(instanceToken()));
      expect(id.platform, TomWorkloadPlatform.gcp);
      expect(id.account, 'tsm-prod');
      expect(id.principal, '1077-compute@developer.gserviceaccount.com');
      expect(id.attributes, containsPair('instanceId', '4242'));
      expect(id.attributes, containsPair('zone', 'europe-west3-a'));
      expect(id.attributes, containsPair('projectNumber', '1077'));
      expect(id.singleUse, isFalse);
      expect(id.expiresAt, now.add(const Duration(hours: 1)));
    });

    test('WI-02: a workload identity token names its project', () async {
      final id = await verifier().verify(
        rsa.sign({
          'iss': 'accounts.google.com',
          'aud': 'https://tsm.example',
          'sub': '99',
          'email': 'gateway@tsm-prod.iam.gserviceaccount.com',
          ...times(),
        }),
      );
      expect(id.account, 'tsm-prod');
      expect(id.principal, 'gateway@tsm-prod.iam.gserviceaccount.com');
    });

    test('WI-02: another project, audience, an unverified e-mail', () async {
      await expectLater(
        verifier(projects: {'other'}).verify(rsa.sign(instanceToken())),
        throwsA(_refusedFor('account')),
      );
      await expectLater(
        verifier().verify(
          rsa.sign({...instanceToken(), 'aud': 'https://other'}),
        ),
        throwsA(_refusedFor('audience')),
      );
      await expectLater(
        verifier().verify(
          rsa.sign({...instanceToken(), 'email_verified': false}),
        ),
        throwsA(_refusedFor('email')),
      );
      await expectLater(
        verifier(
          requireInstance: true,
        ).verify(rsa.sign({...instanceToken()}..remove('google'))),
        throwsA(_refusedFor('instance')),
      );
    });
  });

  group('Azure', () {
    const tenant = '72f988bf-86f1-41af-91ab-2d7cd011db47';
    const mirid =
        '/subscriptions/0b1f6471/resourcegroups/tsm-rg/providers/'
        'Microsoft.ManagedIdentity/userAssignedIdentities/tsm-gateway';
    TomAzureManagedIdentityVerifier verifier({bool requireMi = true}) =>
        TomAzureManagedIdentityVerifier(
          tenants: {tenant},
          audiences: {'api://tsm'},
          requireManagedIdentity: requireMi,
          keys: keySet(),
          clock: clock,
        );
    Map<String, Object?> token() => {
      'iss': 'https://sts.windows.net/$tenant/',
      'aud': 'api://tsm',
      'tid': tenant,
      'oid': 'f00d-object',
      'sub': 'f00d-object',
      'appid': 'app-77',
      'xms_mirid': mirid,
      ...times(),
    };

    test('WI-03: a managed identity token verifies', () async {
      final id = await verifier().verify(rsa.sign(token()));
      expect(id.account, tenant);
      expect(id.principal, 'f00d-object');
      expect(id.attributes, containsPair('appId', 'app-77'));
      expect(id.attributes, containsPair('subscription', '0b1f6471'));
      expect(id.attributes, containsPair('resourceGroup', 'tsm-rg'));
      expect(id.attributes, containsPair('resourceName', 'tsm-gateway'));
      final v2 = await verifier().verify(
        rsa.sign({
          ...token(),
          'iss': 'https://login.microsoftonline.com/$tenant/v2.0',
        }),
      );
      expect(v2.principal, 'f00d-object');
    });

    test('WI-03: another tenant, audience, no managed identity', () async {
      await expectLater(
        verifier().verify(
          rsa.sign({...token(), 'iss': 'https://sts.windows.net/other/'}),
        ),
        throwsA(_refusedFor('issuer')),
      );
      await expectLater(
        verifier().verify(rsa.sign({...token(), 'tid': 'other'})),
        throwsA(_refusedFor('account')),
      );
      await expectLater(
        verifier().verify(rsa.sign({...token(), 'aud': 'api://other'})),
        throwsA(_refusedFor('audience')),
      );
      await expectLater(
        verifier().verify(rsa.sign({...token()}..remove('xms_mirid'))),
        throwsA(_refusedFor('not_managed_identity')),
      );
      expect(
        (await verifier(
          requireMi: false,
        ).verify(rsa.sign({...token()}..remove('xms_mirid')))).principal,
        'f00d-object',
      );
    });
  });

  group('Kubernetes', () {
    Map<String, Object?> token({String namespace = 'tsm', bool pod = true}) => {
      'iss': '$base/cluster',
      'aud': ['tsm'],
      'sub': 'system:serviceaccount:$namespace:gateway',
      ...times(),
      'kubernetes.io': {
        'namespace': namespace,
        'serviceaccount': {'name': 'gateway', 'uid': 'sa-uid'},
        if (pod) 'pod': {'name': 'gateway-7d9', 'uid': 'pod-uid'},
        'node': {'name': 'node-a', 'uid': 'node-uid'},
      },
    };
    TomKubernetesTokenVerifier issuerVerifier({
      Set<String> namespaces = const {'tsm'},
      Set<String> serviceAccounts = const {},
    }) => TomKubernetesTokenVerifier(
      issuer: '$base/cluster',
      audiences: {'tsm'},
      namespaces: namespaces,
      serviceAccounts: serviceAccounts,
      clock: clock,
    );

    test('WI-04: a projected token verifies by the issuer', () async {
      final id = await issuerVerifier().verify(ec.sign(token()));
      expect(id.platform, TomWorkloadPlatform.kubernetes);
      expect(id.account, 'tsm');
      expect(id.principal, 'system:serviceaccount:tsm:gateway');
      expect(id.attributes, {
        'serviceAccount': 'gateway',
        'serviceAccountUid': 'sa-uid',
        'pod': 'gateway-7d9',
        'podUid': 'pod-uid',
        'node': 'node-a',
      });
    });

    test('WI-04: another namespace, account, audience, no pod', () async {
      await expectLater(
        issuerVerifier().verify(ec.sign(token(namespace: 'other'))),
        throwsA(_refusedFor('namespace')),
      );
      await expectLater(
        issuerVerifier(serviceAccounts: {'tsm/admin'}).verify(ec.sign(token())),
        throwsA(_refusedFor('service_account')),
      );
      await expectLater(
        issuerVerifier().verify(ec.sign({...token(), 'aud': 'other'})),
        throwsA(_refusedFor('audience')),
      );
      await expectLater(
        issuerVerifier().verify(ec.sign(token(pod: false))),
        throwsA(_refusedFor('pod')),
      );
      await expectLater(
        issuerVerifier().verify(
          ec.sign({...token(), 'sub': 'system:serviceaccount:kube-system:x'}),
        ),
        throwsA(_refusedFor('principal')),
      );
    });

    TomKubernetesTokenVerifier review() =>
        TomKubernetesTokenVerifier.tokenReview(
          apiServer: base,
          bearer: () async => 'verifier-sa-token',
          audiences: {'tsm'},
          namespaces: {'tsm'},
          clock: clock,
        );
    Map<String, Object?> authenticated(String namespace) => {
      'authenticated': true,
      'audiences': ['tsm'],
      'user': {
        'username': 'system:serviceaccount:$namespace:gateway',
        'uid': 'sa-uid',
        'extra': {
          'authentication.kubernetes.io/pod-name': ['gateway-7d9'],
          'authentication.kubernetes.io/pod-uid': ['pod-uid'],
          'authentication.kubernetes.io/node-name': ['node-a'],
        },
      },
    };

    test('WI-05: the TokenReview API decides', () async {
      final short = ec.sign(token());
      reviews[short] = authenticated('tsm');
      final id = await review().verify(short);
      expect(reviewBearer, 'Bearer verifier-sa-token');
      expect(id.principal, 'system:serviceaccount:tsm:gateway');
      expect(id.attributes['pod'], 'gateway-7d9');
      expect(id.expiresAt, now.add(const Duration(minutes: 5)));
      final soon = ec.sign({
        ...token(),
        'exp': _seconds(now.add(const Duration(minutes: 2))),
      });
      reviews[soon] = authenticated('tsm');
      expect(
        (await review().verify(soon)).expiresAt,
        now.add(const Duration(minutes: 2)),
        reason: 'never longer than the token lives',
      );
    });

    test('WI-05: unauthenticated, another audience or namespace', () async {
      await expectLater(
        review().verify('unknown-token'),
        throwsA(_refusedFor('not_authenticated')),
      );
      reviews['a'] = {
        ...authenticated('tsm'),
        'audiences': ['other'],
      };
      await expectLater(review().verify('a'), throwsA(_refusedFor('audience')));
      reviews['b'] = authenticated('other');
      await expectLater(
        review().verify('b'),
        throwsA(_refusedFor('namespace')),
      );
      final gone = TomKubernetesTokenVerifier.tokenReview(
        apiServer: Uri.parse('http://127.0.0.1:1/'),
        bearer: () async => 'x',
        audiences: {'tsm'},
        clock: clock,
      );
      await expectLater(
        gone.verify('a'),
        throwsA(
          isA<TomWorkloadIdentityException>().having(
            (e) => e.isTransient,
            'isTransient',
            true,
          ),
        ),
      );
    });
  });

  group('AWS GetCallerIdentity', () {
    const caller = TomAwsCredentials(
      accessKeyId: 'AKIADEMOCALLER',
      secretAccessKey: 'demo-caller-secret',
      sessionToken: 'demo-session',
    );
    late Uri sts;
    setUp(() => sts = base.resolve('/sts/'));

    TomAwsCallerIdentityVerifier verifier({
      Set<String> accounts = const {},
      TomWorkloadReplayGuard? guard,
    }) => TomAwsCallerIdentityVerifier(
      serverId: 'tsm.example',
      regions: {'eu-central-1'},
      endpoints: {sts},
      accounts: accounts,
      replayGuard: guard,
      clock: clock,
    );
    String proof({
      String serverId = 'tsm.example',
      TomAwsCredentials credentials = caller,
      DateTime? at,
    }) => TomAwsIdentityProof.create(
      credentials: credentials,
      serverId: serverId,
      region: 'eu-central-1',
      endpoint: sts,
      now: at ?? now,
    );

    test('WI-06: a signed request names its caller through STS', () async {
      final id = await verifier(accounts: {'123456789012'}).verify(proof());
      expect(id.platform, TomWorkloadPlatform.aws);
      expect(id.account, '123456789012');
      expect(
        id.principal,
        'arn:aws:sts::123456789012:assumed-role/tsm-gateway/i-0abc',
      );
      expect(id.attributes, {
        'arn': 'arn:aws:sts::123456789012:assumed-role/tsm-gateway/i-0abc',
        'userId': 'AROADEMO:i-0abc',
        'roleArn': 'arn:aws:iam::123456789012:role/tsm-gateway',
        'roleName': 'tsm-gateway',
        'sessionName': 'i-0abc',
      });
      expect(id.singleUse, isTrue);
      expect(id.expiresAt, now.add(const Duration(minutes: 5)));
    });

    test(
      'WI-06n: two proofs signed in the same second differ by their '
      'nonce and are both accepted; a proof without a nonce still is',
      () async {
        final v = verifier();
        final first = proof();
        final second = proof();
        expect(second, isNot(first));
        Map<String, Object?> headersOf(String p) =>
            (jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(p))))
                    as Map)['headers']
                as Map<String, Object?>;
        final nonce = headersOf(first)[TomAwsIdentityProof.nonceHeader];
        expect(base64Url.decode(base64Url.normalize('$nonce')), hasLength(16));
        expect(
          '${headersOf(first)['authorization']}',
          contains(TomAwsIdentityProof.nonceHeader),
          reason: 'the nonce is signed',
        );
        expect((await v.verify(first)).account, '123456789012');
        expect((await v.verify(second)).account, '123456789012');
        expect(stsCalls, 2);

        // An older caller's proof: the same request without the nonce.
        final legacyHeaders =
            TomAwsV4Signer(
              credentials: caller,
              region: 'eu-central-1',
              service: 'sts',
            ).signedHeaders(
              method: 'POST',
              uri: sts,
              headers: {
                'content-type': TomAwsIdentityProof.contentType,
                TomAwsIdentityProof.serverIdHeader: 'tsm.example',
              },
              payloadHash: TomAwsV4Signer.hashPayload(
                utf8.encode(TomAwsIdentityProof.body),
              ),
              now: now,
            );
        final legacy = base64Url
            .encode(
              utf8.encode(
                jsonEncode({
                  'method': 'POST',
                  'url': sts.toString(),
                  'headers': legacyHeaders,
                  'body': TomAwsIdentityProof.body,
                }),
              ),
            )
            .replaceAll('=', '');
        expect((await v.verify(legacy)).account, '123456789012');
        await expectLater(v.verify(legacy), throwsA(_refusedFor('replayed')));
      },
    );

    test('WI-06: a replayed request is refused before STS sees it', () async {
      final v = verifier();
      final p = proof();
      await v.verify(p);
      await expectLater(v.verify(p), throwsA(_refusedFor('replayed')));
      expect(stsCalls, 1);
    });

    test(
      'WI-06: another server, an expired request, a forged signature',
      () async {
        await expectLater(
          verifier().verify(proof(serverId: 'other.example')),
          throwsA(_refusedFor('server_id')),
        );
        await expectLater(
          verifier().verify(
            proof(at: now.subtract(const Duration(minutes: 6))),
          ),
          throwsA(_refusedFor('expired')),
        );
        await expectLater(
          verifier().verify(
            proof(
              credentials: const TomAwsCredentials(
                accessKeyId: 'AKIADEMOCALLER',
                secretAccessKey: 'guessed',
              ),
            ),
          ),
          throwsA(_refusedFor('sts_refused')),
        );
        expect(stsCalls, 1, reason: 'only the forged signature reached STS');
      },
    );

    test('WI-06: another account, endpoint, request; STS down', () async {
      await expectLater(
        verifier(accounts: {'999999999999'}).verify(proof()),
        throwsA(_refusedFor('account')),
      );
      final elsewhere = TomAwsIdentityProof.create(
        credentials: caller,
        serverId: 'tsm.example',
        region: 'eu-central-1',
        endpoint: Uri.parse('https://attacker.example/'),
        now: now,
      );
      await expectLater(
        verifier().verify(elsewhere),
        throwsA(_refusedFor('endpoint')),
      );
      final json =
          jsonDecode(
                utf8.decode(base64Url.decode(base64Url.normalize(proof()))),
              )
              as Map;
      final other = _b64(
        utf8.encode(jsonEncode({...json, 'body': 'Action=ListUsers'})),
      );
      await expectLater(
        verifier().verify(other),
        throwsA(_refusedFor('request')),
      );
      stsStatus = 503;
      await expectLater(
        verifier().verify(proof()),
        throwsA(
          isA<TomWorkloadIdentityException>().having(
            (e) => e.isTransient,
            'isTransient',
            true,
          ),
        ),
      );
      await expectLater(
        verifier().verify('garbage!'),
        throwsA(
          isA<TomWorkloadIdentityException>().having(
            (e) => e.reason,
            'reason',
            'malformed',
          ),
        ),
      );
    });

    test('WI-06: the replay guard forgets a proof after its window', () async {
      final guard = TomMemoryWorkloadReplayGuard(clock: clock);
      expect(
        await guard.claim('p', now.add(const Duration(minutes: 1))),
        isTrue,
      );
      expect(
        await guard.claim('p', now.add(const Duration(minutes: 1))),
        isFalse,
      );
      now = now.add(const Duration(minutes: 2));
      expect(
        await guard.claim('q', now.add(const Duration(minutes: 1))),
        isTrue,
      );
      expect(guard.size, 1);
    });
  });

  group('AWS instance identity document', () {
    String fixture(String name) =>
        File('test/fixtures/aws_iid/$name').readAsStringSync();
    TomAwsInstanceIdentityVerifier verifier({
      Set<String> accounts = const {},
      Set<String> regions = const {},
      Duration? maxAge,
    }) => TomAwsInstanceIdentityVerifier(
      certificates: [fixture('aws_cert.pem')],
      accounts: accounts,
      regions: regions,
      maxInstanceAge: maxAge,
      clock: clock,
    );

    test('WI-07: the recorded signature verifies, with and without '
        'signed attributes', () async {
      for (final name in ['rsa2048.pem', 'rsa2048_noattr.pem']) {
        final id = await verifier(
          accounts: {'123456789012'},
          regions: {'eu-central-1'},
          maxAge: const Duration(hours: 3),
        ).verify(fixture(name));
        expect(id.account, '123456789012');
        expect(
          id.principal,
          'arn:aws:ec2:eu-central-1:123456789012:instance/i-0123456789abcdef0',
        );
        expect(id.attributes['availabilityZone'], 'eu-central-1a');
        expect(id.attributes['imageId'], 'ami-0abcdef1234567890');
        expect(id.expiresAt, now.add(const Duration(minutes: 5)));
      }
      // The metadata service's form: base64 without the PEM armour.
      final bare = fixture(
        'rsa2048.pem',
      ).split('\n').where((l) => !l.startsWith('-----')).join('\n');
      expect((await verifier().verify(bare)).account, '123456789012');
    });

    test('WI-07: another signer, a changed document, another account, '
        'region or an old instance', () async {
      await expectLater(
        verifier().verify(fixture('rsa2048_other.pem')),
        throwsA(_refusedFor('signature')),
      );
      final der = base64.decode(
        fixture(
          'rsa2048_noattr.pem',
        ).split('\n').where((l) => !l.startsWith('-----')).join(),
      );
      final text = latin1.decode(der);
      final changed = latin1.encode(
        text.replaceFirst('123456789012', '210987654321'),
      );
      await expectLater(
        verifier().verify(base64.encode(changed)),
        throwsA(_refusedFor('signature')),
      );
      await expectLater(
        verifier(accounts: {'999'}).verify(fixture('rsa2048.pem')),
        throwsA(_refusedFor('account')),
      );
      await expectLater(
        verifier(regions: {'us-east-1'}).verify(fixture('rsa2048.pem')),
        throwsA(_refusedFor('region')),
      );
      await expectLater(
        verifier(
          maxAge: const Duration(hours: 1),
        ).verify(fixture('rsa2048.pem')),
        throwsA(_refusedFor('too_old')),
      );
    });
  });
}

/// The fake STS: recomputes the request's signature with the caller's
/// secret and answers its identity, or `null` when the signature is wrong.
String? _sts(
  HttpRequest request,
  String body,
  Map<String, String> secrets,
  Uri base,
) {
  final authorization = request.headers.value('authorization') ?? '';
  final credential = RegExp(
    r'Credential=([^/]+)/[^/]+/([^/]+)/sts/',
  ).firstMatch(authorization);
  final signedNames = RegExp(
    r'SignedHeaders=([^,]+)',
  ).firstMatch(authorization)?.group(1)?.split(';');
  if (credential == null || signedNames == null) return null;
  final secret = secrets[credential.group(1)];
  if (secret == null) return null;
  final amzDate = request.headers.value('x-amz-date')!;
  final at = DateTime.utc(
    int.parse(amzDate.substring(0, 4)),
    int.parse(amzDate.substring(4, 6)),
    int.parse(amzDate.substring(6, 8)),
    int.parse(amzDate.substring(9, 11)),
    int.parse(amzDate.substring(11, 13)),
    int.parse(amzDate.substring(13, 15)),
  );
  final own = {
    for (final name in signedNames)
      if (!const {
        'host',
        'x-amz-date',
        'x-amz-content-sha256',
        'x-amz-security-token',
        'authorization',
      }.contains(name))
        name: request.headers.value(name) ?? '',
  };
  final expected =
      TomAwsV4Signer(
        credentials: TomAwsCredentials(
          accessKeyId: credential.group(1)!,
          secretAccessKey: secret,
          sessionToken: request.headers.value('x-amz-security-token'),
        ),
        region: credential.group(2)!,
        service: 'sts',
      ).signedHeaders(
        method: 'POST',
        uri: base.resolve('/sts/'),
        headers: own,
        payloadHash: TomAwsV4Signer.hashPayload(utf8.encode(body)),
        now: at,
      );
  if (expected['authorization'] != authorization) return null;
  return '<GetCallerIdentityResponse><GetCallerIdentityResult>'
      '<Arn>arn:aws:sts::123456789012:assumed-role/tsm-gateway/i-0abc</Arn>'
      '<UserId>AROADEMO:i-0abc</UserId><Account>123456789012</Account>'
      '</GetCallerIdentityResult></GetCallerIdentityResponse>';
}
