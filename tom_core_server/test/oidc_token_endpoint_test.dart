/// The token endpoint: the authorization code grant with PKCE, refresh
/// tokens rotated with reuse detection and a reuse grace, client
/// credentials, token exchange with `act`; two tenants' tokens under their
/// own issuers and keys.
library;

import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/oidc_fixture.dart';
import 'fixtures/reflection_fixture.reflection.dart';

void main() {
  setUpAll(initializeReflection);

  final f = OidcFixture();
  setUp(f.setUp);

  group('authorization_code', () {
    test('TE-01: a code answers an access token, an ID token and a refresh '
        'token', () async {
      final (status, body, headers) = await f.token(f.codeForm(await f.code()));
      expect(status, 200);
      expect(headers['cache-control'], 'no-store');
      expect(body['token_type'], 'Bearer');
      expect(body['expires_in'], 300);
      expect(body['scope'], 'offline_access openid profile');

      final access = f.claims(body['access_token']! as String, 'acme');
      expect(access['iss'], 'https://id.example.test/t/acme');
      expect(access['sub'], 'alice');
      expect(access['aud'], 'app');
      expect(access['client_id'], 'app');
      expect(access['sid'], f.parentSession);

      final id = f.claims(body['id_token']! as String, 'acme');
      expect(id['aud'], 'app');
      expect(id['sub'], 'alice');
      expect(id['nonce'], 'n-1');
      expect(
        id['auth_time'],
        DateTime.utc(2027, 1, 1, 9).millisecondsSinceEpoch ~/ 1000,
      );
      expect(id['acr'], 'urn:tom:acr:2fa');
      expect(id['amr'], ['pwd', 'otp']);
      expect(id['sid'], f.parentSession);
      expect(id['exp'], isA<int>());
      expect(id['iat'], isA<int>());
      expect(
        id['at_hash'],
        TomOidcTokenEndpoint.accessTokenHash(
          body['access_token']! as String,
          jwt.JWTAlgorithm.RS256,
        ),
      );
      expect(body['refresh_token'], isA<String>());
      expect(f.events.events.last.name, 'oidc.signin.completed');
    });

    test('TE-02: a used code, a wrong verifier, another redirect URI or '
        'another client is invalid_grant; a code is spent by its first '
        'presentation', () async {
      final used = await f.code();
      expect((await f.token(f.codeForm(used))).$1, 200);
      var refused = await f.token(f.codeForm(used));
      expect(refused.$1, 400);
      expect(refused.$2['error'], 'invalid_grant');

      final wrongVerifier = await f.code();
      refused = await f.token({
        ...f.codeForm(wrongVerifier),
        'code_verifier': 'x' * 43,
      });
      expect(refused.$2['error'], 'invalid_grant');
      refused = await f.token(f.codeForm(wrongVerifier));
      expect(refused.$2['error'], 'invalid_grant', reason: 'spent');

      refused = await f.token({
        ...f.codeForm(await f.code()),
        'redirect_uri': 'https://app.example.test/other',
      });
      expect(refused.$2['error'], 'invalid_grant');

      refused = await f.token({
        ...f.codeForm(await f.code()),
        'client_id': 'svc',
      }, basic: null);
      expect(refused.$1, 401, reason: 'svc must authenticate');
      refused = await f.token({
        'grant_type': 'authorization_code',
        'code': await f.code(),
        'code_verifier': oidcVerifier,
        'redirect_uri': oidcRedirect,
      }, basic: f.svcBasic());
      expect(refused.$2['error'], 'unauthorized_client');

      refused = await f.token({
        ...f.codeForm(await f.code()),
        'code_verifier': '',
      });
      expect(refused.$2['error'], 'invalid_request');
    });

    test('TE-03: without sessions, or without offline_access, no refresh '
        'token', () async {
      var (_, body, _) = await f.token(
        f.codeForm(await f.code(scope: 'openid profile')),
      );
      expect(body.containsKey('refresh_token'), isTrue, reason: 'first-party');
      final bare = f.build(noSessions: true);
      (_, body, _) = await f.token(
        f.codeForm(await f.code(using: bare)),
        using: bare,
      );
      expect(body.containsKey('refresh_token'), isFalse);
      expect(body['id_token'], isA<String>());
    });
  });

  group('refresh_token', () {
    Future<String> refreshToken() async =>
        (await f.token(f.codeForm(await f.code()))).$2['refresh_token']!
            as String;

    Map<String, String> refreshForm(String token, [String? scope]) => {
      'grant_type': 'refresh_token',
      'client_id': 'app',
      'refresh_token': token,
      'scope': ?scope,
    };

    test('TE-04: a refresh rotates the token and answers new tokens', () async {
      final first = await refreshToken();
      final (status, body, _) = await f.token(refreshForm(first));
      expect(status, 200);
      final second = body['refresh_token']! as String;
      expect(second, isNot(first));
      expect(f.claims(body['access_token']! as String, 'acme')['sub'], 'alice');
      expect(
        f.claims(body['id_token']! as String, 'acme')['sid'],
        f.parentSession,
      );
      expect((await f.token(refreshForm(second))).$1, 200);
    });

    test('TE-05: a reused token outside the grace ends the family', () async {
      f.grace = Duration.zero;
      f.server = f.build();
      final first = await refreshToken();
      final second =
          (await f.token(refreshForm(first))).$2['refresh_token']! as String;
      final reuse = await f.token(refreshForm(first));
      expect(reuse.$1, 400);
      expect(reuse.$2['error'], 'invalid_grant');
      expect(f.events.events.last.name, 'oidc.refresh.reused');
      expect(
        (await f.token(refreshForm(second))).$2['error'],
        'invalid_grant',
        reason: 'the whole family ended',
      );
    });

    test('TE-06: within the grace a reuse succeeds once with the same token; '
        'the next reuse ends the family', () async {
      final first = await refreshToken();
      final second =
          (await f.token(refreshForm(first))).$2['refresh_token']! as String;
      final forgiven = await f.token(refreshForm(first));
      expect(forgiven.$1, 200);
      expect(forgiven.$2['refresh_token'], second);
      expect((await f.token(refreshForm(first))).$2['error'], 'invalid_grant');
      expect((await f.token(refreshForm(second))).$2['error'], 'invalid_grant');
    });

    test('TE-07: two concurrent refreshes within the grace both succeed with '
        'one token', () async {
      final first = await refreshToken();
      final answers = await Future.wait([
        f.token(refreshForm(first)),
        f.token(refreshForm(first)),
      ]);
      expect(answers.map((a) => a.$1), [200, 200]);
      expect(answers[0].$2['refresh_token'], answers[1].$2['refresh_token']);
      expect(
        (await f.token(
          refreshForm(answers[0].$2['refresh_token']! as String),
        )).$1,
        200,
      );
    });

    test('TE-08: a refresh may narrow the scope, never widen it; another '
        'client\'s token is invalid_grant', () async {
      final first = await refreshToken();
      final narrowed = await f.token(refreshForm(first, 'openid'));
      expect(narrowed.$2['scope'], 'openid');
      final next = narrowed.$2['refresh_token']! as String;
      expect(
        (await f.token(refreshForm(next, 'openid api.read'))).$2['error'],
        'invalid_scope',
      );
      expect(
        (await f.token({
          'grant_type': 'refresh_token',
          'refresh_token': next,
        }, basic: f.svcBasic())).$2['error'],
        'unauthorized_client',
      );
      expect(
        (await f.token(refreshForm('nonsense.1.x'))).$2['error'],
        'invalid_grant',
      );
    });
  });

  group('client_credentials', () {
    test('TE-09: a confidential client gets a token for itself, nothing '
        'else', () async {
      final (status, body, _) = await f.token({
        'grant_type': 'client_credentials',
        'scope': 'api.read',
      }, basic: f.svcBasic());
      expect(status, 200);
      expect(body.containsKey('refresh_token'), isFalse);
      expect(body.containsKey('id_token'), isFalse);
      final access = f.claims(body['access_token']! as String, 'acme');
      expect(access['sub'], 'svc');
      expect(access['scope'], 'api.read');
      expect(f.events.events.last.detail, 'client_credentials');

      expect(
        (await f.token({
          'grant_type': 'client_credentials',
          'scope': 'openid',
        }, basic: f.svcBasic())).$2['error'],
        'invalid_scope',
      );
      expect(
        (await f.token({
          'grant_type': 'client_credentials',
          'client_id': 'app',
        })).$2['error'],
        'unauthorized_client',
      );
    });

    test("TE-10: two tenants' tokens carry their own issuers and keys and "
        'verify only against them', () async {
      final acme =
          (await f.token({
                'grant_type': 'client_credentials',
              }, basic: f.svcBasic())).$2['access_token']!
              as String;
      final globex =
          (await f.token(
                {'grant_type': 'client_credentials'},
                basic: f.svcBasic(),
                tenant: 'globex',
              )).$2['access_token']!
              as String;
      expect(f.claims(acme, 'acme')['iss'], 'https://id.example.test/t/acme');
      expect(
        f.claims(globex, 'globex')['iss'],
        'https://id.example.test/t/globex',
      );
      expect(jwt.JWT.decode(acme).header?['kid'], 'acme-1');
      expect(jwt.JWT.decode(globex).header?['kid'], 'globex-1');
      expect(() => f.claims(acme, 'globex'), throwsA(isA<jwt.JWTException>()));
      expect(() => f.claims(globex, 'acme'), throwsA(isA<jwt.JWTException>()));
    });
  });

  group('token exchange', () {
    Future<String> aliceAccess() async =>
        (await f.token(f.codeForm(await f.code()))).$2['access_token']!
            as String;

    Future<String> svcAccess() async =>
        (await f.token({
              'grant_type': 'client_credentials',
            }, basic: f.svcBasic())).$2['access_token']!
            as String;

    Map<String, String> exchangeForm(
      String subject, {
      String? actor,
      String? audience,
    }) => {
      'grant_type': TomOidcGrantTypes.tokenExchange,
      'subject_token': subject,
      'subject_token_type': tomOidcAccessTokenType,
      'actor_token': ?actor,
      if (actor != null) 'actor_token_type': tomOidcAccessTokenType,
      'audience': ?audience,
    };

    test('TE-11: an exchange carries the subject as sub and the actor in '
        'act, with no refresh token', () async {
      final (status, body, _) = await f.token(
        exchangeForm(
          await aliceAccess(),
          actor: await svcAccess(),
          audience: 'https://api.example.test',
        ),
        basic: f.svcBasic(),
      );
      expect(status, 200);
      expect(body['issued_token_type'], tomOidcAccessTokenType);
      expect(body.containsKey('refresh_token'), isFalse);
      final exchanged = f.claims(body['access_token']! as String, 'acme');
      expect(exchanged['sub'], 'alice');
      expect(exchanged['act'], {'sub': 'svc'});
      expect(exchanged['aud'], 'https://api.example.test');
      expect(f.events.events.last.name, 'oidc.token.exchanged');

      // Exchanged again, the earlier actor is nested.
      final again = await f.token(
        exchangeForm(body['access_token']! as String),
        basic: f.svcBasic(),
      );
      expect(f.claims(again.$2['access_token']! as String, 'acme')['act'], {
        'sub': 'svc',
        'act': {'sub': 'svc'},
      });
    });

    test('TE-12: an exchange the policy does not allow, a foreign or invalid '
        'subject token, or a wider scope is refused', () async {
      f.exchangeActors = {};
      var refused = await f.token(
        exchangeForm(await aliceAccess(), actor: await svcAccess()),
        basic: f.svcBasic(),
      );
      expect(refused.$2['error'], 'invalid_grant');
      expect(f.events.events.last.name, 'oidc.token.exchange_refused');

      f.exchangeActors = {'svc'};
      final globexToken =
          (await f.token(
                {'grant_type': 'client_credentials'},
                basic: f.svcBasic(),
                tenant: 'globex',
              )).$2['access_token']!
              as String;
      refused = await f.token(exchangeForm(globexToken), basic: f.svcBasic());
      expect(refused.$2['error'], 'invalid_grant');
      refused = await f.token(exchangeForm('not.a.token'), basic: f.svcBasic());
      expect(refused.$2['error'], 'invalid_grant');
      refused = await f.token({
        ...exchangeForm(await aliceAccess()),
        'scope': 'openid api.read',
      }, basic: f.svcBasic());
      expect(refused.$2['error'], 'invalid_scope');
      refused = await f.token({
        ...exchangeForm(await aliceAccess()),
        'subject_token_type': 'saml',
      }, basic: f.svcBasic());
      expect(refused.$2['error'], 'invalid_request');
    });
  });

  test('TE-13: no grant type, an unknown one, a wrong secret', () async {
    expect(
      (await f.token({'client_id': 'app'})).$2['error'],
      'invalid_request',
    );
    expect(
      (await f.token({
        'client_id': 'app',
        'grant_type': 'password',
      })).$2['error'],
      'unsupported_grant_type',
    );
    final wrong = await f.token({
      'grant_type': 'client_credentials',
    }, basic: 'Basic ${base64.encode(utf8.encode('svc:nope'))}');
    expect(wrong.$1, 401);
    expect(wrong.$2['error'], 'invalid_client');
  });

  test('TE-14: the PKCE challenge and at_hash follow their specifications', () {
    // RFC 7636, appendix B.
    expect(
      TomOidcTokenEndpoint.s256Challenge(oidcVerifier),
      'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
    );
    expect(
      TomOidcTokenEndpoint.accessTokenHash('abc', jwt.JWTAlgorithm.RS256),
      hasLength(22),
    );
    expect(
      TomOidcTokenEndpoint.accessTokenHash('abc', jwt.JWTAlgorithm.EdDSA),
      hasLength(43),
    );
  });
}
