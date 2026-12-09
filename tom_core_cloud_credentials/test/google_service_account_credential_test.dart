/// The Google service-account credential: the JWT-bearer grant, its cache,
/// and how a failure is classified.
///
/// No test reaches Google. The token endpoint is a [MockClient] answering in
/// the documented format, and the assertion it receives is verified against
/// the public half of a throwaway key pair.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';

// Throwaway keys generated for this suite and used nowhere else. The armour is
// split so a secret scanner reading the source does not mistake them for a
// leaked credential.
const String _rsaPrivatePem =
    '-----BEGIN '
    'PRIVATE KEY-----\n'
    'MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQCo/FWay0VH7DRE\n'
    '5Oatm6Jyx6hqkYhGGKIAr3M4tFzNoHcU5SROPbfYdEg/jLmCcJZuBLfJl4vHL6GG\n'
    'Gsjr84qb5ZWWnqKTG7zTyMOxhxiaSG0LqAou1AxkNwoV142b3YGgi7Tfsjy67mvm\n'
    'E+/fHekQyMnI9s9Br3ZJWHEQHUrXIYV1/aGWyllj2wRC/EMVjLuRV6npFbcuiE0a\n'
    'NR2llEpt/5OTw25eCeJi6EBSBVKZMgwDScPXmt7RXwT643tyEDSYlgkT/bCuozhE\n'
    'Tx29QmmP9IbHBZlVTx51glblnc04CwqyVnOm73eVOJtHJc6e8ZJ6JpzD1st9ARbV\n'
    'vRFWHYLjAgMBAAECggEALqJkZXGPTwfqbNDWsDZxIEflPHOpLd8CZjoFDDMKIV0V\n'
    'P9j0qfryT3PXtGH7l/nGKdp3ddSyqGeGpeGibSsqp1c2bvicWQiglbmj98wWiA1Q\n'
    'upTHKqEuQkHGMLzpwYfhjBLB+bHQfK3rbPU3j1VLymv+88zY6YGonRkhKpdK3g9Z\n'
    'B6ToNHtR4lXlgEEG2+1ByoZTNeY8Cx8ylxiLsQU8pXgTCJsxt0MDYD4DZZ7lmIPV\n'
    'XuPqsle/CS8yBkrAsstx1P900+jSJWx3KLKBRFPeVWX22jjoE8oAz0L7JzpirkVy\n'
    'ODDPE6/JZpUhHZvyOHWQ0xJE+7ih0xmqqIvB2P0iIQKBgQDgpz92FiUAaiI5K62l\n'
    'kiCYnlWLRhowCvruvJC3LcymWAh6s9E93g5Bv8DP2i/UYwKu+Hp4MsfoDoIvvRZ6\n'
    'tEsxN9VEIG8gUEatIyshCA8IwOrV0Tae6CR33rrQQUsUqgCyv3dpnN29azKnNhez\n'
    'qSk45IbzVH1lgK1VsOHZsndU+wKBgQDAkJrmGNfC1BLgH2VjcA6p37pjT8LpComi\n'
    'yPI9SL7Br+2/fjgxinmt5YT6XgpFvj8/G/JnnBH9LJgcBYoYIY61EYaRcAmRC2gr\n'
    'mQjlUAkwJ9bt6EB3LNjUJhyeFDUjnGQwoeR05kYycdYO+mvIZ53sssRDzhsC6ENd\n'
    '6tEMfEkVOQKBgHDQrFbRsg0uPzd0jsQ5yLK7uHuzXY1IxlDDUu0aS84xITj1OhuW\n'
    'epRcBiibCi/e9McHMwFPhwIq3we4LiS6i5QQ1MFchFG23nct1QfGcz5TGtr7MDHG\n'
    'pCGqMShJ0blz0dvxuLbJtrTbs1kzGd34EiJm6LojcMFbSDBjHlfjfnenAoGBAJTz\n'
    'Ba34B2Tfb95GysEY227Q7LaG6sgh64asEpwO2eat86PMuSCw8R/uymZzOVTrLLbf\n'
    'Iii8kzmXNe1u53t08ZLjhIiY9f1oqmIW1MezmffSyTBrFvpYCTxIYphwHw51mRX5\n'
    'E+LMf/3jCeW6FIcGhySgvqmIEmK0T++kg6E5vboZAoGAXuHpp5rmM+p8MeRR8310\n'
    'KPrAI2+uIsV7zVeMbB6XqzSIBSa6GV8+iL+R5bz3jPD1Z+yHfZ+caRPx+E+jZIW4\n'
    'tpqJyu6Rbt3kVhV2jipc/+kXzN50jIONOau4fT3ZcLKumDwUkOOyUN5FPf6/SBQa\n'
    '+lPVVNSZPxQKbSvUfWj/wi0=\n'
    '-----END '
    'PRIVATE KEY-----\n';

const String _rsaPublicPem =
    '-----BEGIN '
    'PUBLIC KEY-----\n'
    'MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAqPxVmstFR+w0ROTmrZui\n'
    'cseoapGIRhiiAK9zOLRczaB3FOUkTj232HRIP4y5gnCWbgS3yZeLxy+hhhrI6/OK\n'
    'm+WVlp6ikxu808jDsYcYmkhtC6gKLtQMZDcKFdeNm92BoIu037I8uu5r5hPv3x3p\n'
    'EMjJyPbPQa92SVhxEB1K1yGFdf2hlspZY9sEQvxDFYy7kVep6RW3LohNGjUdpZRK\n'
    'bf+Tk8NuXgniYuhAUgVSmTIMA0nD15re0V8E+uN7chA0mJYJE/2wrqM4RE8dvUJp\n'
    'j/SGxwWZVU8edYJW5Z3NOAsKslZzpu93lTibRyXOnvGSeiacw9bLfQEW1b0RVh2C\n'
    '4wIDAQAB\n'
    '-----END '
    'PUBLIC KEY-----\n';

/// A [TomPushExchange] whose every answer is scripted.

class _FakeClock {
  _FakeClock(this._now);
  DateTime _now;
  DateTime call() => _now;
  void advance(Duration by) => _now = _now.add(by);
}

/// A token endpoint answering each request with [answer], recording them.
class _TokenEndpoint {
  _TokenEndpoint(this.answer);
  final http.Response Function(http.Request request) answer;
  final List<http.Request> requests = [];
  late final MockClient client = MockClient((request) async {
    requests.add(request);
    return answer(request);
  });
}

http.Response _json(int status, Map<String, Object?> body) =>
    http.Response(jsonEncode(body), status);

String _keyFile({String? email = 'bus@demo.iam.gserviceaccount.com'}) =>
    jsonEncode({
      'type': 'service_account',
      'project_id': 'demo-project',
      'private_key': _rsaPrivatePem,
      'client_email': ?email,
      'token_uri': 'https://oauth2.example.com/token',
    });

Matcher _credentialKey(String key, {required bool transient}) => throwsA(
  isA<TomCloudCredentialException>()
      .having((e) => e.key, 'key', key)
      .having((e) => e.isTransient, 'isTransient', transient),
);

void main() {
  group('TomGoogleServiceAccountCredential', () {
    test('exchanges a signed assertion and caches the token', () async {
      final clock = _FakeClock(DateTime.utc(2026, 10, 7, 12));
      final endpoint = _TokenEndpoint(
        (_) => _json(200, {'access_token': 'ya29.a', 'expires_in': 3599}),
      );
      final credential = TomGoogleServiceAccountCredential.fromJson(
        _keyFile(),
        scope: TomGoogleServiceAccountCredential.cloudPlatformScope,
        httpClient: endpoint.client,
        now: clock.call,
      );
      expect(credential.projectId, 'demo-project');
      expect(
        credential.tokenUri.toString(),
        'https://oauth2.example.com/token',
      );
      expect(await credential.token(), 'ya29.a');

      final request = endpoint.requests.single;
      expect(request.method, 'POST');
      expect(request.url.toString(), 'https://oauth2.example.com/token');
      expect(
        request.headers['Content-Type'],
        startsWith('application/x-www-form-urlencoded'),
      );
      final form = Uri.splitQueryString(request.body);
      expect(form['grant_type'], 'urn:ietf:params:oauth:grant-type:jwt-bearer');
      final assertion = jwt.JWT.verify(
        form['assertion']!,
        jwt.RSAPublicKey(_rsaPublicPem),
        // Minted on the fixed clock, which the real one has long passed.
        checkExpiresIn: false,
      );
      expect(assertion.payload['iss'], 'bus@demo.iam.gserviceaccount.com');
      expect(
        assertion.payload['scope'],
        TomGoogleServiceAccountCredential.cloudPlatformScope,
      );
      expect(assertion.payload['aud'], 'https://oauth2.example.com/token');

      clock.advance(const Duration(minutes: 50));
      expect(await credential.token(), 'ya29.a');
      expect(endpoint.requests, hasLength(1), reason: 'cached');
      clock.advance(const Duration(minutes: 6));
      await credential.token();
      expect(endpoint.requests, hasLength(2), reason: 'renewed before expiry');
    });

    test('invalidate forces a fresh token', () async {
      var issued = 0;
      final endpoint = _TokenEndpoint(
        (_) => _json(200, {'access_token': 'ya29.${++issued}'}),
      );
      final credential = TomGoogleServiceAccountCredential.fromJson(
        _keyFile(),
        scope: 'https://www.googleapis.com/auth/pubsub',
        httpClient: endpoint.client,
      );
      expect(await credential.token(), 'ya29.1');
      credential.invalidate();
      expect(await credential.token(), 'ya29.2');
    });

    test('the token endpoint defaults to Google\'s', () {
      final credential = TomGoogleServiceAccountCredential(
        clientEmail: 'bus@demo.iam.gserviceaccount.com',
        privateKeyPem: _rsaPrivatePem,
        scope: TomGoogleServiceAccountCredential.cloudPlatformScope,
      );
      expect(
        credential.tokenUri,
        TomGoogleServiceAccountCredential.defaultTokenUri,
      );
      expect(credential.projectId, isNull);
    });

    test('a key file without client_email, or not JSON, is refused', () {
      expect(
        () => TomGoogleServiceAccountCredential.fromJson(
          _keyFile(email: null),
          scope: 's',
        ),
        _credentialKey(
          'cloud_credentials.service_account.bad_json',
          transient: false,
        ),
      );
      expect(
        () =>
            TomGoogleServiceAccountCredential.fromJson('{not json', scope: 's'),
        _credentialKey(
          'cloud_credentials.service_account.bad_json',
          transient: false,
        ),
      );
    });

    test('a key that is not an RSA private key is refused', () {
      expect(
        () => TomGoogleServiceAccountCredential(
          clientEmail: 'bus@demo.iam.gserviceaccount.com',
          privateKeyPem: 'not a key',
          scope: 's',
        ),
        _credentialKey(
          'cloud_credentials.service_account.bad_key',
          transient: false,
        ),
      );
    });

    test('a refused grant is permanent', () async {
      final credential = TomGoogleServiceAccountCredential.fromJson(
        _keyFile(),
        scope: 's',
        httpClient: _TokenEndpoint(
          (_) => _json(400, {'error': 'invalid_grant'}),
        ).client,
      );
      await expectLater(
        credential.token(),
        throwsA(
          isA<TomCloudCredentialException>()
              .having(
                (e) => e.key,
                'key',
                'cloud_credentials.service_account.refused',
              )
              .having((e) => e.isTransient, 'isTransient', false)
              .having((e) => e.statusCode, 'statusCode', 400)
              .having(
                (e) => e.parameters?['providerCode'],
                'providerCode',
                'invalid_grant',
              ),
        ),
      );
    });

    test('an unreachable or failing token endpoint is transient', () async {
      final down = TomGoogleServiceAccountCredential.fromJson(
        _keyFile(),
        scope: 's',
        httpClient: _TokenEndpoint(
          (_) => throw const SocketException('refused'),
        ).client,
      );
      await expectLater(
        down.token(),
        _credentialKey(
          'cloud_credentials.service_account.unavailable',
          transient: true,
        ),
      );
      for (final status in [408, 425, 429, 503]) {
        final failing = TomGoogleServiceAccountCredential.fromJson(
          _keyFile(),
          scope: 's',
          httpClient: _TokenEndpoint((_) => http.Response('', status)).client,
        );
        await expectLater(
          failing.token(),
          _credentialKey(
            'cloud_credentials.service_account.unavailable',
            transient: true,
          ),
          reason: 'status $status',
        );
      }
    });

    test('a 200 without an access token is a refusal', () async {
      final credential = TomGoogleServiceAccountCredential.fromJson(
        _keyFile(),
        scope: 's',
        httpClient: _TokenEndpoint((_) => _json(200, {})).client,
      );
      await expectLater(
        credential.token(),
        _credentialKey(
          'cloud_credentials.service_account.refused',
          transient: false,
        ),
      );
    });
  });
}
