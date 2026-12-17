// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// STS against a fake that checks Signature Version 4 with the caller's
/// secret and answers in the shape of AWS's documented responses:
/// AssumeRole, GetSessionToken and AssumeRoleWithWebIdentity (unsigned), the
/// refusals and their keys, the renewing sources (IRSA from the
/// environment), the shared files' profiles, and Pod Identity's token file.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';

const _keys = TomAwsCredentials(
  accessKeyId: 'AKIAIOSFODNN7EXAMPLE',
  secretAccessKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
);

String _credentials(String id, String expiration) =>
    '<Credentials>'
    '<AccessKeyId>$id</AccessKeyId>'
    '<SecretAccessKey>wJalrXUtnFEMI/K7MDENG/bPxRfiCYzEXAMPLEKEY</SecretAccessKey>'
    '<SessionToken>AQoDYXdzEPT//////////wEXAMPLEtc764bNrC9SAPBSM22w</SessionToken>'
    '<Expiration>$expiration</Expiration>'
    '</Credentials>';

/// AssumeRole's answer, as AWS's API reference shows it.
String _assumeRoleAnswer(String id, String expiration) =>
    '<AssumeRoleResponse xmlns="https://sts.amazonaws.com/doc/2011-06-15/">'
    '<AssumeRoleResult>'
    '<AssumedRoleUser>'
    '<Arn>arn:aws:sts::123456789012:assumed-role/demo/TestAR</Arn>'
    '<AssumedRoleId>ARO123EXAMPLE123:TestAR</AssumedRoleId>'
    '</AssumedRoleUser>'
    '${_credentials(id, expiration)}'
    '<PackedPolicySize>6</PackedPolicySize>'
    '</AssumeRoleResult>'
    '<ResponseMetadata><RequestId>c6104cbe-af31-11e0-8154-cbc7ccf896c7'
    '</RequestId></ResponseMetadata>'
    '</AssumeRoleResponse>';

String _sessionTokenAnswer(String expiration) =>
    '<GetSessionTokenResponse xmlns="https://sts.amazonaws.com/doc/2011-06-15/">'
    '<GetSessionTokenResult>${_credentials('ASIASESSION', expiration)}'
    '</GetSessionTokenResult>'
    '</GetSessionTokenResponse>';

String _webIdentityAnswer(String id, String expiration) =>
    '<AssumeRoleWithWebIdentityResponse '
    'xmlns="https://sts.amazonaws.com/doc/2011-06-15/">'
    '<AssumeRoleWithWebIdentityResult>'
    '<SubjectFromWebIdentityToken>system:serviceaccount:tsm:vault'
    '</SubjectFromWebIdentityToken>'
    '<Audience>sts.amazonaws.com</Audience>'
    '<AssumedRoleUser>'
    '<Arn>arn:aws:sts::123456789012:assumed-role/vault/tom-web-identity</Arn>'
    '<AssumedRoleId>AROACLKWSDQRAOEXAMPLE:tom-web-identity</AssumedRoleId>'
    '</AssumedRoleUser>'
    '${_credentials(id, expiration)}'
    '<Provider>arn:aws:iam::123456789012:oidc-provider/oidc.eks.example</Provider>'
    '</AssumeRoleWithWebIdentityResult>'
    '</AssumeRoleWithWebIdentityResponse>';

const _accessDenied =
    '<ErrorResponse xmlns="https://sts.amazonaws.com/doc/2011-06-15/">'
    '<Error><Type>Sender</Type><Code>AccessDenied</Code>'
    '<Message>User: arn:aws:iam::123456789012:user/dev is not authorized to '
    'perform: sts:AssumeRole on resource: arn:aws:iam::123456789012:role/x'
    '</Message></Error>'
    '<RequestId>4f4a3c0e-example</RequestId></ErrorResponse>';

/// Whether [request] carries a Signature Version 4 that [secrets] (by access
/// key id) reproduces.
bool _signedCorrectly(http.Request request, Map<String, String> secrets) {
  final authorization = request.headers['authorization'] ?? '';
  final match = RegExp(
    r'Credential=([^/]+)/(\d{8})/([^/]+)/([^/]+)/aws4_request, '
    r'SignedHeaders=([^,]+), Signature=([0-9a-f]+)',
  ).firstMatch(authorization);
  if (match == null) return false;
  final secret = secrets[match.group(1)];
  if (secret == null) return false;
  final amzDate = request.headers['x-amz-date']!;
  final at = DateTime.utc(
    int.parse(amzDate.substring(0, 4)),
    int.parse(amzDate.substring(4, 6)),
    int.parse(amzDate.substring(6, 8)),
    int.parse(amzDate.substring(9, 11)),
    int.parse(amzDate.substring(11, 13)),
    int.parse(amzDate.substring(13, 15)),
  );
  const generated = {
    'host',
    'x-amz-date',
    'x-amz-content-sha256',
    'x-amz-security-token',
  };
  final expected =
      TomAwsV4Signer(
        credentials: TomAwsCredentials(
          accessKeyId: match.group(1)!,
          secretAccessKey: secret,
          sessionToken: request.headers['x-amz-security-token'],
        ),
        region: match.group(3)!,
        service: match.group(4)!,
      ).signedHeaders(
        method: request.method,
        uri: request.url,
        headers: {
          for (final name in match.group(5)!.split(';'))
            if (!generated.contains(name)) name: request.headers[name] ?? '',
        },
        payloadHash: TomAwsV4Signer.hashPayload(request.bodyBytes),
        now: at,
      );
  return expected['authorization'] == authorization;
}

void main() {
  var now = DateTime.utc(2026, 12, 17, 10);
  DateTime clock() => now;
  late List<http.Request> seen;
  late Map<String, String> secrets;
  // The fake STS: answers by action, refuses a wrong signature.
  late http.Response Function(Map<String, String> form) answer;

  MockClient sts() => MockClient((request) async {
    seen.add(request);
    final form = Uri.splitQueryString(request.body);
    if (form['Action'] != 'AssumeRoleWithWebIdentity' &&
        !_signedCorrectly(request, secrets)) {
      return http.Response(
        '<ErrorResponse><Error><Code>SignatureDoesNotMatch</Code>'
        '<Message>The request signature we calculated does not match'
        '</Message></Error></ErrorResponse>',
        403,
      );
    }
    return answer(form);
  });

  setUp(() {
    now = DateTime.utc(2026, 12, 17, 10);
    seen = [];
    secrets = {_keys.accessKeyId: _keys.secretAccessKey};
    answer = (form) => switch (form['Action']) {
      'AssumeRole' => http.Response(
        _assumeRoleAnswer('ASIAROLE', '2026-12-17T11:00:00Z'),
        200,
      ),
      'GetSessionToken' => http.Response(
        _sessionTokenAnswer('2026-12-17T11:00:00Z'),
        200,
      ),
      'AssumeRoleWithWebIdentity' => http.Response(
        _webIdentityAnswer('ASIAWEB', '2026-12-17T11:00:00Z'),
        200,
      ),
      _ => http.Response('', 400),
    };
  });

  TomAwsSts client({String region = 'us-east-1'}) =>
      TomAwsSts(region: region, httpClient: sts(), clock: clock);

  TypeMatcher<TomCloudCredentialException> refused(
    String key, {
    bool transient = false,
  }) => isA<TomCloudCredentialException>()
      .having((e) => e.key, 'key', key)
      .having((e) => e.isTransient, 'isTransient', transient);

  group('the STS client', () {
    test('STS-01: AssumeRole is signed and answers the role session', () async {
      final temporary = await client().assumeRole(
        credentials: _keys,
        roleArn: 'arn:aws:iam::123456789012:role/demo',
        sessionName: 'TestAR',
        externalId: '123ABC',
        durationSeconds: 1800,
      );
      expect(temporary.credentials.accessKeyId, 'ASIAROLE');
      expect(temporary.credentials.sessionToken, startsWith('AQoDYXdzEPT'));
      expect(temporary.expiration, DateTime.utc(2026, 12, 17, 11));
      expect(
        temporary.assumedRoleArn,
        'arn:aws:sts::123456789012:assumed-role/demo/TestAR',
      );
      expect(temporary.assumedRoleId, 'ARO123EXAMPLE123:TestAR');
      final request = seen.single;
      expect(request.url, Uri.parse('https://sts.amazonaws.com/'));
      expect(request.headers['authorization'], contains('/us-east-1/sts/'));
      expect(Uri.splitQueryString(request.body), {
        'Action': 'AssumeRole',
        'Version': '2011-06-15',
        'RoleArn': 'arn:aws:iam::123456789012:role/demo',
        'RoleSessionName': 'TestAR',
        'DurationSeconds': '1800',
        'ExternalId': '123ABC',
      });
      expect(temporary.toCredentialProcessJson(), {
        'Version': 1,
        'AccessKeyId': 'ASIAROLE',
        'SecretAccessKey': 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYzEXAMPLEKEY',
        'SessionToken': temporary.credentials.sessionToken,
        'Expiration': '2026-12-17T11:00:00.000Z',
      });
    });

    test('STS-02: GetSessionToken, regional, with a second factor', () async {
      final temporary = await client(region: 'eu-central-1').getSessionToken(
        credentials: _keys,
        serialNumber: 'arn:aws:iam::123456789012:mfa/dev',
        tokenCode: '123456',
      );
      expect(temporary.credentials.accessKeyId, 'ASIASESSION');
      expect(temporary.assumedRoleArn, isNull);
      expect(
        seen.single.url,
        Uri.parse('https://sts.eu-central-1.amazonaws.com/'),
      );
      expect(
        seen.single.headers['authorization'],
        contains('/eu-central-1/sts/'),
      );
      expect(Uri.splitQueryString(seen.single.body)['TokenCode'], '123456');
    });

    test('STS-03: AssumeRoleWithWebIdentity is unsigned, the token the '
        'proof', () async {
      final temporary = await client().assumeRoleWithWebIdentity(
        webIdentityToken: 'eyJhbGciOiJSUzI1NiJ9.e30.sig',
        roleArn: 'arn:aws:iam::123456789012:role/vault',
        sessionName: 'tom-web-identity',
      );
      expect(temporary.credentials.accessKeyId, 'ASIAWEB');
      expect(temporary.subject, 'system:serviceaccount:tsm:vault');
      expect(temporary.audience, 'sts.amazonaws.com');
      expect(seen.single.headers['authorization'], isNull);
      expect(
        Uri.splitQueryString(seen.single.body)['WebIdentityToken'],
        'eyJhbGciOiJSUzI1NiJ9.e30.sig',
      );
    });

    test('STS-04: a refusal names its code; a wrong secret is refused by '
        'the signature', () async {
      answer = (_) => http.Response(_accessDenied, 403);
      await expectLater(
        client().assumeRole(
          credentials: _keys,
          roleArn: 'arn:aws:iam::123456789012:role/x',
          sessionName: 'TestAR',
        ),
        throwsA(
          refused(
            'cloud_credentials.aws_sts.refused',
          ).having((e) => e.parameters?['code'], 'code', 'AccessDenied'),
        ),
      );
      secrets = {_keys.accessKeyId: 'another-secret'};
      await expectLater(
        client().getSessionToken(credentials: _keys),
        throwsA(
          refused('cloud_credentials.aws_sts.refused').having(
            (e) => e.parameters?['code'],
            'code',
            'SignatureDoesNotMatch',
          ),
        ),
      );
    });

    test('STS-05: throttling and 5xx are transient, an unreachable STS too, '
        'an answer without credentials malformed', () async {
      answer = (_) => http.Response(
        '<ErrorResponse><Error><Code>Throttling</Code></Error></ErrorResponse>',
        400,
      );
      await expectLater(
        client().getSessionToken(credentials: _keys),
        throwsA(refused('cloud_credentials.aws_sts.refused', transient: true)),
      );
      answer = (_) => http.Response('', 503);
      await expectLater(
        client().getSessionToken(credentials: _keys),
        throwsA(refused('cloud_credentials.aws_sts.refused', transient: true)),
      );
      answer = (_) => http.Response('<GetSessionTokenResponse/>', 200);
      await expectLater(
        client().getSessionToken(credentials: _keys),
        throwsA(refused('cloud_credentials.aws_sts.malformed')),
      );
      final down = TomAwsSts(
        httpClient: MockClient((_) async => throw http.ClientException('x')),
      );
      await expectLater(
        down.getSessionToken(credentials: _keys),
        throwsA(
          refused('cloud_credentials.aws_sts.unavailable', transient: true),
        ),
      );
    });

    test('STS-06: a duration or session name STS refuses is refused '
        'before sending', () async {
      await expectLater(
        client().getSessionToken(credentials: _keys, durationSeconds: 600),
        throwsA(refused('cloud_credentials.aws_sts.invalid')),
      );
      await expectLater(
        client().assumeRole(
          credentials: _keys,
          roleArn: 'arn:aws:iam::1:role/x',
          sessionName: 'has space',
        ),
        throwsA(refused('cloud_credentials.aws_sts.invalid')),
      );
      expect(seen, isEmpty);
      expect(tomAwsSessionName('tsm/host one:app'), 'tsm-host-one-app');
      expect(tomAwsSessionName('x' * 70).length, 64);
      expect(tomAwsSessionName('a'), 'a-');
    });
  });

  group('renewing sources', () {
    test('STS-07: an assumed role is renewed five minutes before expiry, '
        'once for concurrent callers', () async {
      var expiry = DateTime.utc(2026, 12, 17, 11);
      var minted = 0;
      answer = (form) {
        minted++;
        return http.Response(
          _assumeRoleAnswer('ASIA$minted', expiry.toIso8601String()),
          200,
        );
      };
      final role = TomAwsAssumedRoleCredentials(
        baseCredentials: () async => _keys,
        roleArn: 'arn:aws:iam::123456789012:role/demo',
        sessionName: 'TestAR',
        sts: client(),
        clock: clock,
      );
      final both = await Future.wait([role.current(), role.current()]);
      expect(both.map((c) => c.accessKeyId), ['ASIA1', 'ASIA1']);
      expect(minted, 1);
      now = DateTime.utc(2026, 12, 17, 10, 54);
      expect((await role.source()).accessKeyId, 'ASIA1');
      now = DateTime.utc(2026, 12, 17, 10, 56);
      expiry = DateTime.utc(2026, 12, 17, 12);
      expect((await role.current()).accessKeyId, 'ASIA2');
      role.invalidate();
      expect((await role.current()).accessKeyId, 'ASIA3');
    });

    test('STS-08: IRSA from the environment reads the token file at every '
        'renewal', () async {
      var token = 'token-1';
      final read = <String>[];
      final irsa = TomAwsWebIdentityCredentials.fromEnvironment(
        {
          'AWS_ROLE_ARN': 'arn:aws:iam::123456789012:role/vault',
          'AWS_WEB_IDENTITY_TOKEN_FILE': '/var/run/secrets/eks/token',
          'AWS_REGION': 'eu-central-1',
        },
        readFile: (path) async {
          read.add(path);
          return '$token\n';
        },
        httpClient: sts(),
        clock: clock,
      )!;
      expect(irsa.sessionName, 'tom-web-identity');
      expect(irsa.sts.endpoint.host, 'sts.eu-central-1.amazonaws.com');
      expect((await irsa.current()).accessKeyId, 'ASIAWEB');
      expect(
        Uri.splitQueryString(seen.last.body)['WebIdentityToken'],
        'token-1',
      );
      token = 'token-2';
      irsa.invalidate();
      await irsa.current();
      expect(
        Uri.splitQueryString(seen.last.body)['WebIdentityToken'],
        'token-2',
      );
      expect(read, [
        '/var/run/secrets/eks/token',
        '/var/run/secrets/eks/token',
      ]);
      expect(
        TomAwsWebIdentityCredentials.fromEnvironment({
          'AWS_ROLE_ARN': 'arn:aws:iam::1:role/x',
        }),
        isNull,
      );
    });

    test('STS-09: an unreadable token file is no_token', () async {
      final irsa = TomAwsWebIdentityCredentials(
        token: () async => throw const FormatException('gone'),
        roleArn: 'arn:aws:iam::1:role/x',
        sessionName: 'tom',
        sts: client(),
      );
      await expectLater(
        irsa.current(),
        throwsA(refused('cloud_credentials.aws_sts.no_token')),
      );
    });
  });

  group('profiles', () {
    const credentialsFile = '''
[default]
aws_access_key_id = AKIAIOSFODNN7EXAMPLE
aws_secret_access_key = wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY

[temporary]
aws_access_key_id = ASIATEMP
aws_secret_access_key = temp-secret
aws_session_token = temp-token
''';
    const configFile = '''
[default]
region = us-east-1

[profile admin]
role_arn = arn:aws:iam::123456789012:role/demo
source_profile = default
external_id = 123ABC
role_session_name = TestAR
region = eu-central-1
duration_seconds = 1800
s3 =
  max_concurrent_requests = 20

[profile pod]
role_arn = arn:aws:iam::123456789012:role/vault
web_identity_token_file = /var/run/token

[profile loop-a]
role_arn = arn:aws:iam::1:role/a
source_profile = loop-b

[profile loop-b]
role_arn = arn:aws:iam::1:role/b
source_profile = loop-a

[profile sso]
sso_session = corp
sso_account_id = 123456789012
sso_role_name = Admin

[profile process]
credential_process = /usr/local/bin/creds

[profile empty]
region = us-west-2

[sso-session corp]
sso_start_url = https://corp.awsapps.com/start
''';
    final profiles = TomAwsProfiles.parse(
      credentialsFile: credentialsFile,
      configFile: configFile,
    );

    test('STS-10: static keys, a session token, and the profile name from '
        'the environment', () async {
      expect(
        (await profiles.source('default')()).accessKeyId,
        _keys.accessKeyId,
      );
      final temporary = await profiles.source('temporary')();
      expect(temporary.sessionToken, 'temp-token');
      expect(TomAwsProfiles.profileNameOf({}), 'default');
      expect(TomAwsProfiles.profileNameOf({'AWS_PROFILE': 'admin'}), 'admin');
      expect(profiles.profiles['admin']!.region, 'eu-central-1');
      expect(profiles.profiles['admin']!['s3'], isNull);
      expect(profiles.profiles.containsKey('corp'), isFalse);
    });

    test('STS-11: a role assumed with its source profile\'s keys', () async {
      final admin = profiles.source('admin', httpClient: sts(), clock: clock);
      expect((await admin()).accessKeyId, 'ASIAROLE');
      final request = seen.single;
      expect(request.url.host, 'sts.eu-central-1.amazonaws.com');
      expect(
        Uri.splitQueryString(request.body),
        containsPair('ExternalId', '123ABC'),
      );
      expect(
        Uri.splitQueryString(request.body),
        containsPair('RoleSessionName', 'TestAR'),
      );
      expect(
        Uri.splitQueryString(request.body),
        containsPair('DurationSeconds', '1800'),
      );
      expect(request.headers['authorization'], contains(_keys.accessKeyId));
    });

    test('STS-12: a web identity profile reads its token file', () async {
      final pod = profiles.source(
        'pod',
        httpClient: sts(),
        readFile: (path) async => 'pod-token-from-$path',
        clock: clock,
      );
      expect((await pod()).accessKeyId, 'ASIAWEB');
      expect(
        Uri.splitQueryString(seen.single.body)['WebIdentityToken'],
        'pod-token-from-/var/run/token',
      );
    });

    test('STS-13: unknown, incomplete, cyclic and unsupported profiles', () {
      expect(
        () => profiles.source('nobody'),
        throwsA(refused('cloud_credentials.aws_profile.unknown')),
      );
      expect(
        () => profiles.source('empty'),
        throwsA(refused('cloud_credentials.aws_profile.incomplete')),
      );
      expect(
        () => profiles.source('loop-a'),
        throwsA(refused('cloud_credentials.aws_profile.cycle')),
      );
      for (final name in ['sso', 'process']) {
        expect(
          () => profiles.source(name),
          throwsA(refused('cloud_credentials.aws_profile.unsupported')),
        );
      }
    });
  });

  group('EKS Pod Identity', () {
    test('STS-14: the container endpoint gets the token file\'s token, read '
        'at every fetch', () async {
      var token = 'pod-token-1';
      final seenTokens = <String?>[];
      final role = TomAwsRoleCredentials(
        environment: {
          'AWS_CONTAINER_CREDENTIALS_FULL_URI':
              'http://169.254.170.23/v1/credentials',
          'AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE':
              '/var/run/secrets/pods.eks.amazonaws.com/serviceaccount/token',
        },
        readFile: (_) async => '$token\n',
        client: MockClient((request) async {
          seenTokens.add(request.headers['authorization']);
          return http.Response(
            jsonEncode({
              'AccessKeyId': 'ASIAPOD',
              'SecretAccessKey': 's',
              'Token': 't',
              'Expiration': '2026-12-17T11:00:00Z',
            }),
            200,
          );
        }),
        clock: clock,
      );
      expect((await role.current()).accessKeyId, 'ASIAPOD');
      token = 'pod-token-2';
      now = DateTime.utc(2026, 12, 17, 10, 56);
      await role.current();
      expect(seenTokens, ['pod-token-1', 'pod-token-2']);
    });

    test('STS-15: an unreadable token file is no_token', () async {
      final role = TomAwsRoleCredentials(
        environment: {
          'AWS_CONTAINER_CREDENTIALS_FULL_URI': 'http://169.254.170.23/v1/c',
          'AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE': '/nowhere',
        },
        readFile: (_) async => throw const FormatException('gone'),
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      await expectLater(
        role.current(),
        throwsA(refused('cloud_credentials.aws_role.no_token')),
      );
    });
  });
}
