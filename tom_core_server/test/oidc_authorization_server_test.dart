/// The authorization server's first part: discovery per issuer, client
/// authentication by Basic, the form and none, and the reference hooks.
library;

import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

/// Two tenants' issuers with their own key sets.
class _Issuers implements TomOidcIssuerResolver {
  static const sets = {
    'acme': {
      'keys': [
        {'kid': 'acme-1', 'kty': 'RSA', 'alg': 'RS256'},
      ],
    },
    'globex': {
      'keys': [
        {'kid': 'globex-1', 'kty': 'EC', 'alg': 'ES256'},
      ],
    },
  };

  @override
  Future<TomOidcIssuer?> resolve(String segment) async =>
      sets.containsKey(segment)
      ? TomOidcIssuer(
          tenant: segment,
          segment: segment,
          issuer: 'https://id.example.test/t/$segment',
        )
      : null;

  @override
  Future<Map<String, Object?>> keySet(TomOidcIssuer issuer) async =>
      sets[issuer.segment]!;

  @override
  Future<TomJwtConfiguration> signingFor(TomOidcIssuer issuer) async =>
      throw TomOidcError.serverError('No keys in this suite.');

  @override
  Future<jwt.JWTKey?> verificationKeyFor(
    TomOidcIssuer issuer,
    String token,
  ) async => null;
}

const _acme = TomOidcIssuer(
  tenant: 'acme',
  segment: 'acme',
  issuer: 'https://id.example.test/t/acme',
);

Request _tokenRequest({
  String body = '',
  String? basic,
  String type = 'application/x-www-form-urlencoded',
}) => Request(
  'POST',
  Uri.parse('https://id.example.test/t/acme/token'),
  body: body,
  headers: {'content-type': type, 'authorization': ?basic},
);

String _basic(String id, String secret) =>
    'Basic ${base64.encode(utf8.encode('${Uri.encodeQueryComponent(id)}:${Uri.encodeQueryComponent(secret)}'))}';

Matcher _oidcError(String error, {int status = 400}) => throwsA(
  isA<TomOidcError>()
      .having((e) => e.error, 'error', error)
      .having((e) => e.status, 'status', status),
);

void main() {
  late TomMemoryOidcClientRegistry registry;
  late TomMemoryOidcAuditSink events;
  late TomAuthorizationServer server;
  final secret = TomOidcClient.generateSecret();

  setUp(() {
    registry = TomMemoryOidcClientRegistry()
      ..register(
        TomOidcClient(
          clientId: 'basic-app',
          secretHash: TomOidcClient.hashSecret(secret),
        ),
        tenant: 'acme',
      )
      ..register(
        TomOidcClient(
          clientId: 'post app',
          authMethod: TomOidcClientAuthMethod.clientSecretPost,
          secretHash: TomOidcClient.hashSecret(secret),
        ),
        tenant: 'acme',
      )
      ..register(
        TomOidcClient(
          clientId: 'spa',
          authMethod: TomOidcClientAuthMethod.none,
        ),
        tenant: 'acme',
      );
    events = TomMemoryOidcAuditSink();
    server = TomAuthorizationServer(
      issuers: _Issuers(),
      clients: registry,
      audit: events,
    );
  });

  tearDown(TomProtocolFeatures.reset);

  group('discovery', () {
    Future<Response> discover(String segment) {
      final router = Router();
      server.mountRoutes(router);
      return router.call(
        Request(
          'GET',
          Uri.parse(
            'https://id.example.test/t/$segment/.well-known/openid-configuration',
          ),
        ),
      );
    }

    test('AS-01: each issuer answers its own document', () async {
      final acme = await discover('acme');
      final globex = await discover('globex');
      expect(acme.statusCode, 200);
      expect(acme.headers['content-type'], startsWith('application/json'));
      final a = jsonDecode(await acme.readAsString()) as Map;
      final g = jsonDecode(await globex.readAsString()) as Map;

      expect(a['issuer'], 'https://id.example.test/t/acme');
      expect(g['issuer'], 'https://id.example.test/t/globex');
      expect(
        a['jwks_uri'],
        'https://id.example.test/t/acme/.well-known/jwks.json',
      );
      expect(
        g['jwks_uri'],
        'https://id.example.test/t/globex/.well-known/jwks.json',
      );
      expect(a['id_token_signing_alg_values_supported'], ['RS256']);
      expect(g['id_token_signing_alg_values_supported'], ['ES256']);
      expect(
        a['authorization_endpoint'],
        'https://id.example.test/t/acme/authorize',
      );
      expect(a['token_endpoint'], 'https://id.example.test/t/acme/token');
      expect(a['userinfo_endpoint'], 'https://id.example.test/t/acme/userinfo');
      expect(
        a['introspection_endpoint'],
        'https://id.example.test/t/acme/introspect',
      );
      expect(a['revocation_endpoint'], 'https://id.example.test/t/acme/revoke');
      expect(
        a['end_session_endpoint'],
        'https://id.example.test/t/acme/logout',
      );
      expect(a['response_types_supported'], ['code']);
      expect(a['code_challenge_methods_supported'], ['S256']);
      expect(a['grant_types_supported'], TomOidcGrantTypes.all);
      expect(a['token_endpoint_auth_methods_supported'], [
        'client_secret_basic',
        'client_secret_post',
        'none',
      ]);
      expect(a['scopes_supported'], containsAll(['openid', 'profile']));
      expect(a['claims_supported'], containsAll(['sub', 'email']));
      expect(a['authorization_response_iss_parameter_supported'], isTrue);
    });

    test('AS-02: a path no issuer is at answers 404', () async {
      expect((await discover('initech')).statusCode, 404);
    });

    test('AS-03: installed, the feature mounts discovery and claims the '
        'Basic scheme', () async {
      TomProtocolFeatures.install([server]);
      final router = Router();
      TomProtocolFeatures.mountAll(router);
      final answer = await router.call(
        Request(
          'GET',
          Uri.parse(
            'https://id.example.test/t/acme/.well-known/openid-configuration',
          ),
        ),
      );
      expect(answer.statusCode, 200);
      expect(TomRequestAuthenticators.readsScheme('Basic'), isTrue);
      expect(
        server.openApiPaths.keys,
        contains('/t/{segment}/.well-known/openid-configuration'),
      );
    });

    test('AS-03b: each issuer serves the key set its jwks_uri names, from '
        'the issuer hook', () async {
      final router = Router();
      server.mountRoutes(router);
      Future<Response> keys(String segment) => router.call(
        Request(
          'GET',
          Uri.parse('https://id.example.test/t/$segment/.well-known/jwks.json'),
        ),
      );
      final acme = await keys('acme');
      expect(acme.statusCode, 200);
      expect(acme.headers['content-type'], 'application/jwk-set+json');
      expect(
        jsonDecode(await acme.readAsString()),
        await server.issuers.keySet(_acme),
      );
      expect((await keys('initech')).statusCode, 404);
    });
  });

  group('client authentication', () {
    Future<TomOidcClient> authenticate(Request request) async =>
        server.authenticateClient(
          _acme,
          request,
          await TomAuthorizationServer.readForm(request),
        );

    test(
      'AS-04: Basic, the form and none each authenticate their client',
      () async {
        expect(
          (await authenticate(
            _tokenRequest(basic: _basic('basic-app', secret)),
          )).clientId,
          'basic-app',
        );
        expect(
          (await authenticate(
            _tokenRequest(
              body:
                  'client_id=post+app&client_secret=${Uri.encodeQueryComponent(secret)}',
            ),
          )).clientId,
          'post app',
        );
        expect(
          (await authenticate(_tokenRequest(body: 'client_id=spa'))).clientId,
          'spa',
        );
        expect(events.events.map((e) => e.name), [
          'oidc.client.authenticated',
          'oidc.client.authenticated',
          'oidc.client.authenticated',
        ]);
      },
    );

    test('AS-05: a wrong secret answers invalid_client, 401 with '
        'WWW-Authenticate', () async {
      await expectLater(
        authenticate(_tokenRequest(basic: _basic('basic-app', 'wrong'))),
        _oidcError('invalid_client', status: 401),
      );
      await expectLater(
        authenticate(
          _tokenRequest(body: 'client_id=post+app&client_secret=wrong'),
        ),
        _oidcError('invalid_client', status: 401),
      );
      try {
        await authenticate(_tokenRequest(basic: _basic('basic-app', 'wrong')));
        fail('refused');
      } on TomOidcError catch (error) {
        final response = error.toResponse();
        expect(response.statusCode, 401);
        expect(
          response.headers['www-authenticate'],
          'Basic realm="https://id.example.test/t/acme"',
        );
        expect(response.headers['cache-control'], 'no-store');
        expect(jsonDecode(await response.readAsString()), {
          'error': 'invalid_client',
          'error_description': 'The client secret is wrong.',
        });
      }
      expect(events.events.last.name, 'oidc.client.refused');
      expect(events.events.last.outcome, TomAuditOutcome.denied);
      expect(events.events.last.detail, 'invalid_client');
    });

    test('AS-06: an unknown client, a missing secret and another method than '
        "the registered one answer invalid_client", () async {
      for (final request in [
        _tokenRequest(basic: _basic('nobody', secret)),
        _tokenRequest(body: 'client_id=basic-app'),
        _tokenRequest(
          body:
              'client_id=basic-app&client_secret=${Uri.encodeQueryComponent(secret)}',
        ),
        _tokenRequest(basic: _basic('spa', 'anything')),
        _tokenRequest(),
      ]) {
        await expectLater(
          authenticate(request),
          _oidcError('invalid_client', status: 401),
        );
      }
    });

    test('AS-07: two methods, two client ids, a repeated parameter, a body '
        'that is no form answer invalid_request', () async {
      for (final request in [
        _tokenRequest(
          basic: _basic('basic-app', secret),
          body: 'client_secret=${Uri.encodeQueryComponent(secret)}',
        ),
        _tokenRequest(
          basic: _basic('basic-app', secret),
          body: 'client_id=spa',
        ),
        _tokenRequest(body: 'client_id=spa&client_id=spa'),
        _tokenRequest(body: '{}', type: 'application/json'),
        _tokenRequest(basic: 'Basic %%%'),
      ]) {
        await expectLater(authenticate(request), _oidcError('invalid_request'));
      }
    });
  });

  group('the reference hooks', () {
    final client = TomOidcClient(
      clientId: 'app',
      secretHash: TomOidcClient.hashSecret('s'),
      scopes: const {'openid', 'profile', 'offline_access'},
      grantTypes: const {
        TomOidcGrantTypes.authorizationCode,
        TomOidcGrantTypes.refreshToken,
        TomOidcGrantTypes.tokenExchange,
      },
      redirectUris: const ['https://app.example.test/cb'],
    );

    test('AS-08: secrets are kept as hashes and compared exactly', () {
      expect(client.secretHash, startsWith('sha256:'));
      expect(client.secretHash, isNot(contains('s ')));
      expect(client.verifySecret('s'), isTrue);
      expect(client.verifySecret('S'), isFalse);
      expect(TomOidcClient.generateSecret(), hasLength(43));
      expect(client.allowsRedirectUri('https://app.example.test/cb'), isTrue);
      expect(client.allowsRedirectUri('https://app.example.test/cb/'), isFalse);
    });

    test('AS-09: the scope policy grants the client\'s own scopes and '
        'refuses others', () async {
      const policy = TomDefaultOidcScopePolicy(extraScopes: {'todo.read'});
      expect(policy.supportedScopes, containsAll(['openid', 'todo.read']));
      expect(await policy.grantedScopes(_acme, client, {'openid', 'profile'}), {
        'openid',
        'profile',
      });
      await expectLater(
        policy.grantedScopes(_acme, client, {'openid', 'email'}),
        _oidcError('invalid_scope'),
      );
      await expectLater(
        policy.grantedScopes(_acme, client, {'unknown'}),
        _oidcError('invalid_scope'),
      );
      expect(await policy.audienceFor(_acme, client, {'openid'}), ['app']);
      expect(
        await policy.audienceFor(_acme, client, {
          'openid',
        }, resource: 'https://api.example.test'),
        ['https://api.example.test'],
      );
    });

    test('AS-10: the grant policy: registered grants, refresh tokens with '
        'offline_access, token exchange closed unless allowed', () async {
      const closed = TomDefaultOidcGrantPolicy();
      const exchange = TomOidcTokenExchange(subject: 'x', actor: 'y');
      expect(
        await closed.mayUseGrant(
          _acme,
          client,
          TomOidcGrantTypes.authorizationCode,
        ),
        isTrue,
      );
      expect(
        await closed.mayUseGrant(
          _acme,
          client,
          TomOidcGrantTypes.clientCredentials,
        ),
        isFalse,
      );
      expect(
        await closed.mayIssueRefreshToken(_acme, client, {'offline_access'}),
        isTrue,
      );
      expect(
        await closed.mayIssueRefreshToken(_acme, client, {'openid'}),
        isFalse,
      );
      expect(await closed.mayExchange(_acme, client, exchange), isFalse);
      final open = TomDefaultOidcGrantPolicy(
        exchangeAllowed: (issuer, client, e) async => e.actor == 'y',
      );
      expect(await open.mayExchange(_acme, client, exchange), isTrue);
    });

    test('AS-11: consents are kept per issuer, subject and client', () async {
      final store = TomMemoryOidcConsentStore();
      await store.grant(_acme, 'alice', 'app', {'openid'});
      await store.grant(_acme, 'alice', 'app', {'profile'});
      expect(await store.granted(_acme, 'alice', 'app'), {'openid', 'profile'});
      expect(await store.granted(_acme, 'bob', 'app'), isEmpty);
      const globex = TomOidcIssuer(
        tenant: 'globex',
        segment: 'globex',
        issuer: 'https://id.example.test/t/globex',
      );
      expect(await store.granted(globex, 'alice', 'app'), isEmpty);
      await store.revoke(_acme, 'alice', 'app');
      expect(await store.granted(_acme, 'alice', 'app'), isEmpty);
    });

    test('AS-12: the claims provider releases claims by scope', () async {
      final provider = TomMapOidcClaimsProvider({
        'alice': {
          'name': 'Alice',
          'email': 'alice@example.test',
          'email_verified': true,
          'secret': 'never',
        },
      });
      TomOidcClaimsRequest request(Set<String> scopes) => TomOidcClaimsRequest(
        issuer: _acme,
        client: client,
        subject: 'alice',
        scopes: scopes,
      );
      expect(await provider.idTokenClaims(request({'openid'})), isEmpty);
      expect(await provider.userinfoClaims(request({'openid', 'profile'})), {
        'name': 'Alice',
      });
      expect(await provider.idTokenClaims(request({'email'})), {
        'email': 'alice@example.test',
        'email_verified': true,
      });
      expect(await provider.accessTokenClaims(request({'email'})), isEmpty);
      expect(provider.supportedClaims, isNot(contains('secret')));
    });

    test('AS-13: the user-authentication references sign in as told', () async {
      final user = TomOidcAuthenticatedUser(
        subject: 'alice',
        authTime: DateTime.utc(2027),
        amr: const ['pwd', 'otp'],
        acr: 'urn:tom:acr:2fa',
        sessionId: 's1',
      );
      final request = TomOidcAuthenticationRequest(
        issuer: _acme,
        client: client,
        request: Request('GET', Uri.parse('https://id.example.test/')),
        prompt: const {'login'},
      );
      final fixed = await TomFixedOidcUserAuthentication(
        user,
      ).authenticate(request);
      expect((fixed as TomOidcSignedIn).user.amr, ['pwd', 'otp']);
      final callback = await TomCallbackOidcUserAuthentication(
        (r) async => r.prompt.contains('none')
            ? const TomOidcInteractionRefused('login_required')
            : TomOidcInteractionRequired(Response.found('/sign-in')),
      ).authenticate(request);
      expect((callback as TomOidcInteractionRequired).response.statusCode, 302);
    });

    test('AS-14: the rate-limit classes put the sign-in side in '
        'authentication and the token-using side in authorization', () {
      const classes = TomDefaultOidcRateLimitClasses();
      expect(classes.classOf(TomOidcOperations.token), 'authentication');
      expect(classes.classOf(TomOidcOperations.authorize), 'authentication');
      expect(classes.classOf(TomOidcOperations.introspect), 'authorization');
      expect(classes.classOf(TomOidcOperations.discovery), isNull);
      final registry = TomRateLimitOperations(classes.operations());
      expect(
        registry[TomOidcOperations.userinfo]?.rateLimitClass,
        'authorization',
      );
      expect(registry.all, hasLength(TomOidcOperations.all.length));
    });

    test('AS-15: the issuer URL of an endpoint', () {
      expect(_acme.endpoint('token'), 'https://id.example.test/t/acme/token');
      expect(
        const TomOidcIssuer(
          tenant: null,
          segment: 'x',
          issuer: 'https://id.example.test/t/x/',
        ).endpoint('token'),
        'https://id.example.test/t/x/token',
      );
    });
  });

  test('AS-16: each OAuth error has its key, status and error code', () {
    final errors = {
      'oidc.invalid_request': TomOidcError.invalidRequest('x'),
      'oidc.invalid_client': TomOidcError.invalidClient('x', realm: 'r'),
      'oidc.invalid_grant': TomOidcError.invalidGrant('x'),
      'oidc.unauthorized_client': TomOidcError.unauthorizedClient('x'),
      'oidc.unsupported_grant_type': TomOidcError.unsupportedGrantType('x'),
      'oidc.invalid_scope': TomOidcError.invalidScope('x'),
      'oidc.access_denied': TomOidcError.accessDenied('x'),
    };
    errors.forEach((key, error) {
      expect(error.key, key);
      expect(error.error, key.substring('oidc.'.length));
      expect(error.clientThrow, isFalse);
    });
    expect(errors['oidc.invalid_client']!.status, 401);
    expect(errors['oidc.access_denied']!.status, 403);
    expect(errors['oidc.invalid_grant']!.status, 400);
  });
}
