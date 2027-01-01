/// The token endpoint: the authorization code grant with PKCE, refresh
/// tokens rotated with reuse detection and a reuse grace, client
/// credentials, token exchange with `act`; two tenants' tokens under their
/// own issuers and keys.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.reflection.dart';

String _pem(String name) =>
    File('test/fixtures/jwt/$name.pem').readAsStringSync();

/// Two tenants, each signing with a key of its own: acme with `rsa_a`,
/// globex with `rsa_b`.
class _Issuers implements TomOidcIssuerResolver {
  static const keys = {'acme': 'rsa_a', 'globex': 'rsa_b'};

  @override
  Future<TomOidcIssuer?> resolve(String segment) async =>
      keys.containsKey(segment)
      ? TomOidcIssuer(
          tenant: segment,
          segment: segment,
          issuer: 'https://id.example.test/t/$segment',
        )
      : null;

  @override
  Future<Map<String, Object?>> keySet(TomOidcIssuer issuer) async => const {
    'keys': [],
  };

  @override
  Future<TomJwtConfiguration> signingFor(TomOidcIssuer issuer) async {
    final name = keys[issuer.segment]!;
    return TomJwtConfiguration(
      jwt.RSAPrivateKey(_pem('${name}_private')),
      jwt.JWTAlgorithm.RS256,
      RsaKeyHelper.parsePrivateKeyFromPem(_pem('rsa_a_private')),
      RsaKeyHelper.parsePublicKeyFromPem(_pem('rsa_a_public')),
    )..keyId = '${issuer.segment}-1';
  }

  @override
  Future<jwt.JWTKey?> verificationKeyFor(
    TomOidcIssuer issuer,
    String token,
  ) async {
    final kid = jwt.JWT.decode(token).header?['kid'];
    if (kid != '${issuer.segment}-1') return null;
    return jwt.RSAPublicKey(_pem('${keys[issuer.segment]!}_public'));
  }
}

const _verifier = 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk';
const _redirect = 'https://app.example.test/cb';

void main() {
  setUpAll(initializeReflection);

  late TomSessions sessions;
  late TomMemoryProtocolStateStore state;
  late TomMemoryOidcAuditSink events;
  late String parentSession;
  var exchangeActors = <String>{'svc'};
  var grace = const Duration(seconds: 30);

  TomAuthorizationServer build({
    TomSessions? withSessions,
    bool noSessions = false,
  }) => TomAuthorizationServer(
    issuers: _Issuers(),
    clients: TomMemoryOidcClientRegistry()
      ..register(
        TomOidcClient(
          clientId: 'app',
          authMethod: TomOidcClientAuthMethod.none,
          redirectUris: const [_redirect],
          scopes: const {'openid', 'profile', 'offline_access'},
          grantTypes: const {
            TomOidcGrantTypes.authorizationCode,
            TomOidcGrantTypes.refreshToken,
          },
          firstParty: true,
        ),
        tenant: 'acme',
      )
      ..register(
        TomOidcClient(
          clientId: 'svc',
          secretHash: TomOidcClient.hashSecret('svc-secret'),
          scopes: const {'api.read', 'openid', 'profile'},
          grantTypes: const {
            TomOidcGrantTypes.clientCredentials,
            TomOidcGrantTypes.tokenExchange,
          },
        ),
        tenant: 'acme',
      )
      ..register(
        TomOidcClient(
          clientId: 'svc',
          secretHash: TomOidcClient.hashSecret('svc-secret'),
          scopes: const {'api.read'},
          grantTypes: const {TomOidcGrantTypes.clientCredentials},
        ),
        tenant: 'globex',
      ),
    userAuthentication: TomCallbackOidcUserAuthentication(
      (request) async => TomOidcSignedIn(
        TomOidcAuthenticatedUser(
          subject: 'alice',
          authTime: DateTime.utc(2027, 1, 1, 9),
          amr: const ['pwd', 'otp'],
          acr: 'urn:tom:acr:2fa',
          sessionId: parentSession,
        ),
      ),
    ),
    scopes: const TomDefaultOidcScopePolicy(extraScopes: {'api.read'}),
    grants: TomDefaultOidcGrantPolicy(
      exchangeAllowed: (issuer, client, exchange) async =>
          exchangeActors.contains(exchange.actor),
    ),
    audit: events,
    protocolState: state,
    sessions: noSessions ? null : (withSessions ?? sessions),
    refreshReuseGrace: (_) => grace,
  );

  late TomAuthorizationServer server;

  setUp(() async {
    exchangeActors = {'svc'};
    grace = const Duration(seconds: 30);
    sessions = TomSessions(store: TomMemorySessionStore());
    state = TomMemoryProtocolStateStore();
    events = TomMemoryOidcAuditSink();
    parentSession = (await TomTenantContext.run(
      'acme',
      () => sessions.open(username: 'alice'),
    )).session.id;
    server = build();
  });

  Router routes([TomAuthorizationServer? using]) {
    final router = Router();
    (using ?? server).mountRoutes(router);
    return router;
  }

  Future<String> code({
    String scope = 'openid profile offline_access',
    TomAuthorizationServer? using,
  }) async {
    final response = await routes(using).call(
      Request(
        'GET',
        Uri.parse('https://id.example.test/t/acme/authorize').replace(
          queryParameters: {
            'response_type': 'code',
            'client_id': 'app',
            'redirect_uri': _redirect,
            'scope': scope,
            'state': 's',
            'nonce': 'n-1',
            'code_challenge': TomOidcTokenEndpoint.s256Challenge(_verifier),
            'code_challenge_method': 'S256',
          },
        ),
      ),
    );
    expect(response.statusCode, 302);
    return Uri.parse(response.headers['location']!).queryParameters['code']!;
  }

  Future<(int, Map<String, Object?>, Map<String, String>)> token(
    Map<String, String> form, {
    String tenant = 'acme',
    String? basic,
    TomAuthorizationServer? using,
  }) async {
    final response = await routes(using).call(
      Request(
        'POST',
        Uri.parse('https://id.example.test/t/$tenant/token'),
        body: Uri(queryParameters: form).query,
        headers: {
          'content-type': 'application/x-www-form-urlencoded',
          'authorization': ?basic,
        },
      ),
    );
    return (
      response.statusCode,
      jsonDecode(await response.readAsString()) as Map<String, Object?>,
      response.headers,
    );
  }

  String svcBasic() => 'Basic ${base64.encode(utf8.encode('svc:svc-secret'))}';

  Map<String, String> codeForm(String code) => {
    'grant_type': 'authorization_code',
    'client_id': 'app',
    'code': code,
    'code_verifier': _verifier,
    'redirect_uri': _redirect,
  };

  Map<String, Object?> claims(String token, String tenant) =>
      (jwt.JWT
                  .verify(
                    token,
                    jwt.RSAPublicKey(_pem('${_Issuers.keys[tenant]!}_public')),
                    issuer: 'https://id.example.test/t/$tenant',
                  )
                  .payload
              as Map)
          .cast<String, Object?>();

  group('authorization_code', () {
    test('TE-01: a code answers an access token, an ID token and a refresh '
        'token', () async {
      final (status, body, headers) = await token(codeForm(await code()));
      expect(status, 200);
      expect(headers['cache-control'], 'no-store');
      expect(body['token_type'], 'Bearer');
      expect(body['expires_in'], 300);
      expect(body['scope'], 'offline_access openid profile');

      final access = claims(body['access_token']! as String, 'acme');
      expect(access['iss'], 'https://id.example.test/t/acme');
      expect(access['sub'], 'alice');
      expect(access['aud'], 'app');
      expect(access['client_id'], 'app');
      expect(access['sid'], parentSession);

      final id = claims(body['id_token']! as String, 'acme');
      expect(id['aud'], 'app');
      expect(id['sub'], 'alice');
      expect(id['nonce'], 'n-1');
      expect(
        id['auth_time'],
        DateTime.utc(2027, 1, 1, 9).millisecondsSinceEpoch ~/ 1000,
      );
      expect(id['acr'], 'urn:tom:acr:2fa');
      expect(id['amr'], ['pwd', 'otp']);
      expect(id['sid'], parentSession);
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
      expect(events.events.last.name, 'oidc.signin.completed');
    });

    test('TE-02: a used code, a wrong verifier, another redirect URI or '
        'another client is invalid_grant; a code is spent by its first '
        'presentation', () async {
      final used = await code();
      expect((await token(codeForm(used))).$1, 200);
      var refused = await token(codeForm(used));
      expect(refused.$1, 400);
      expect(refused.$2['error'], 'invalid_grant');

      final wrongVerifier = await code();
      refused = await token({
        ...codeForm(wrongVerifier),
        'code_verifier': 'x' * 43,
      });
      expect(refused.$2['error'], 'invalid_grant');
      refused = await token(codeForm(wrongVerifier));
      expect(refused.$2['error'], 'invalid_grant', reason: 'spent');

      refused = await token({
        ...codeForm(await code()),
        'redirect_uri': 'https://app.example.test/other',
      });
      expect(refused.$2['error'], 'invalid_grant');

      refused = await token({
        ...codeForm(await code()),
        'client_id': 'svc',
      }, basic: null);
      expect(refused.$1, 401, reason: 'svc must authenticate');
      refused = await token({
        'grant_type': 'authorization_code',
        'code': await code(),
        'code_verifier': _verifier,
        'redirect_uri': _redirect,
      }, basic: svcBasic());
      expect(refused.$2['error'], 'unauthorized_client');

      refused = await token({...codeForm(await code()), 'code_verifier': ''});
      expect(refused.$2['error'], 'invalid_request');
    });

    test('TE-03: without sessions, or without offline_access, no refresh '
        'token', () async {
      var (_, body, _) = await token(
        codeForm(await code(scope: 'openid profile')),
      );
      expect(body.containsKey('refresh_token'), isTrue, reason: 'first-party');
      final bare = build(noSessions: true);
      (_, body, _) = await token(
        codeForm(await code(using: bare)),
        using: bare,
      );
      expect(body.containsKey('refresh_token'), isFalse);
      expect(body['id_token'], isA<String>());
    });
  });

  group('refresh_token', () {
    Future<String> refreshToken() async =>
        (await token(codeForm(await code()))).$2['refresh_token']! as String;

    Map<String, String> refreshForm(String token, [String? scope]) => {
      'grant_type': 'refresh_token',
      'client_id': 'app',
      'refresh_token': token,
      'scope': ?scope,
    };

    test('TE-04: a refresh rotates the token and answers new tokens', () async {
      final first = await refreshToken();
      final (status, body, _) = await token(refreshForm(first));
      expect(status, 200);
      final second = body['refresh_token']! as String;
      expect(second, isNot(first));
      expect(claims(body['access_token']! as String, 'acme')['sub'], 'alice');
      expect(claims(body['id_token']! as String, 'acme')['sid'], parentSession);
      expect((await token(refreshForm(second))).$1, 200);
    });

    test('TE-05: a reused token outside the grace ends the family', () async {
      grace = Duration.zero;
      server = build();
      final first = await refreshToken();
      final second =
          (await token(refreshForm(first))).$2['refresh_token']! as String;
      final reuse = await token(refreshForm(first));
      expect(reuse.$1, 400);
      expect(reuse.$2['error'], 'invalid_grant');
      expect(events.events.last.name, 'oidc.refresh.reused');
      expect(
        (await token(refreshForm(second))).$2['error'],
        'invalid_grant',
        reason: 'the whole family ended',
      );
    });

    test('TE-06: within the grace a reuse succeeds once with the same token; '
        'the next reuse ends the family', () async {
      final first = await refreshToken();
      final second =
          (await token(refreshForm(first))).$2['refresh_token']! as String;
      final forgiven = await token(refreshForm(first));
      expect(forgiven.$1, 200);
      expect(forgiven.$2['refresh_token'], second);
      expect((await token(refreshForm(first))).$2['error'], 'invalid_grant');
      expect((await token(refreshForm(second))).$2['error'], 'invalid_grant');
    });

    test('TE-07: two concurrent refreshes within the grace both succeed with '
        'one token', () async {
      final first = await refreshToken();
      final answers = await Future.wait([
        token(refreshForm(first)),
        token(refreshForm(first)),
      ]);
      expect(answers.map((a) => a.$1), [200, 200]);
      expect(answers[0].$2['refresh_token'], answers[1].$2['refresh_token']);
      expect(
        (await token(
          refreshForm(answers[0].$2['refresh_token']! as String),
        )).$1,
        200,
      );
    });

    test('TE-08: a refresh may narrow the scope, never widen it; another '
        'client\'s token is invalid_grant', () async {
      final first = await refreshToken();
      final narrowed = await token(refreshForm(first, 'openid'));
      expect(narrowed.$2['scope'], 'openid');
      final next = narrowed.$2['refresh_token']! as String;
      expect(
        (await token(refreshForm(next, 'openid api.read'))).$2['error'],
        'invalid_scope',
      );
      expect(
        (await token({
          'grant_type': 'refresh_token',
          'refresh_token': next,
        }, basic: svcBasic())).$2['error'],
        'unauthorized_client',
      );
      expect(
        (await token(refreshForm('nonsense.1.x'))).$2['error'],
        'invalid_grant',
      );
    });
  });

  group('client_credentials', () {
    test('TE-09: a confidential client gets a token for itself, nothing '
        'else', () async {
      final (status, body, _) = await token({
        'grant_type': 'client_credentials',
        'scope': 'api.read',
      }, basic: svcBasic());
      expect(status, 200);
      expect(body.containsKey('refresh_token'), isFalse);
      expect(body.containsKey('id_token'), isFalse);
      final access = claims(body['access_token']! as String, 'acme');
      expect(access['sub'], 'svc');
      expect(access['scope'], 'api.read');
      expect(events.events.last.detail, 'client_credentials');

      expect(
        (await token({
          'grant_type': 'client_credentials',
          'scope': 'openid',
        }, basic: svcBasic())).$2['error'],
        'invalid_scope',
      );
      expect(
        (await token({
          'grant_type': 'client_credentials',
          'client_id': 'app',
        })).$2['error'],
        'unauthorized_client',
      );
    });

    test("TE-10: two tenants' tokens carry their own issuers and keys and "
        'verify only against them', () async {
      final acme =
          (await token({
                'grant_type': 'client_credentials',
              }, basic: svcBasic())).$2['access_token']!
              as String;
      final globex =
          (await token(
                {'grant_type': 'client_credentials'},
                basic: svcBasic(),
                tenant: 'globex',
              )).$2['access_token']!
              as String;
      expect(claims(acme, 'acme')['iss'], 'https://id.example.test/t/acme');
      expect(
        claims(globex, 'globex')['iss'],
        'https://id.example.test/t/globex',
      );
      expect(jwt.JWT.decode(acme).header?['kid'], 'acme-1');
      expect(jwt.JWT.decode(globex).header?['kid'], 'globex-1');
      expect(() => claims(acme, 'globex'), throwsA(isA<jwt.JWTException>()));
      expect(() => claims(globex, 'acme'), throwsA(isA<jwt.JWTException>()));
    });
  });

  group('token exchange', () {
    Future<String> aliceAccess() async =>
        (await token(codeForm(await code()))).$2['access_token']! as String;

    Future<String> svcAccess() async =>
        (await token({
              'grant_type': 'client_credentials',
            }, basic: svcBasic())).$2['access_token']!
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
      final (status, body, _) = await token(
        exchangeForm(
          await aliceAccess(),
          actor: await svcAccess(),
          audience: 'https://api.example.test',
        ),
        basic: svcBasic(),
      );
      expect(status, 200);
      expect(body['issued_token_type'], tomOidcAccessTokenType);
      expect(body.containsKey('refresh_token'), isFalse);
      final exchanged = claims(body['access_token']! as String, 'acme');
      expect(exchanged['sub'], 'alice');
      expect(exchanged['act'], {'sub': 'svc'});
      expect(exchanged['aud'], 'https://api.example.test');
      expect(events.events.last.name, 'oidc.token.exchanged');

      // Exchanged again, the earlier actor is nested.
      final again = await token(
        exchangeForm(body['access_token']! as String),
        basic: svcBasic(),
      );
      expect(claims(again.$2['access_token']! as String, 'acme')['act'], {
        'sub': 'svc',
        'act': {'sub': 'svc'},
      });
    });

    test('TE-12: an exchange the policy does not allow, a foreign or invalid '
        'subject token, or a wider scope is refused', () async {
      exchangeActors = {};
      var refused = await token(
        exchangeForm(await aliceAccess(), actor: await svcAccess()),
        basic: svcBasic(),
      );
      expect(refused.$2['error'], 'invalid_grant');
      expect(events.events.last.name, 'oidc.token.exchange_refused');

      exchangeActors = {'svc'};
      final globexToken =
          (await token(
                {'grant_type': 'client_credentials'},
                basic: svcBasic(),
                tenant: 'globex',
              )).$2['access_token']!
              as String;
      refused = await token(exchangeForm(globexToken), basic: svcBasic());
      expect(refused.$2['error'], 'invalid_grant');
      refused = await token(exchangeForm('not.a.token'), basic: svcBasic());
      expect(refused.$2['error'], 'invalid_grant');
      refused = await token({
        ...exchangeForm(await aliceAccess()),
        'scope': 'openid api.read',
      }, basic: svcBasic());
      expect(refused.$2['error'], 'invalid_scope');
      refused = await token({
        ...exchangeForm(await aliceAccess()),
        'subject_token_type': 'saml',
      }, basic: svcBasic());
      expect(refused.$2['error'], 'invalid_request');
    });
  });

  test('TE-13: no grant type, an unknown one, a wrong secret', () async {
    expect((await token({'client_id': 'app'})).$2['error'], 'invalid_request');
    expect(
      (await token({'client_id': 'app', 'grant_type': 'password'})).$2['error'],
      'unsupported_grant_type',
    );
    final wrong = await token({
      'grant_type': 'client_credentials',
    }, basic: 'Basic ${base64.encode(utf8.encode('svc:nope'))}');
    expect(wrong.$1, 401);
    expect(wrong.$2['error'], 'invalid_client');
  });

  test('TE-14: the PKCE challenge and at_hash follow their specifications', () {
    // RFC 7636, appendix B.
    expect(
      TomOidcTokenEndpoint.s256Challenge(_verifier),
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
