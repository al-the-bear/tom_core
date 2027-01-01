/// The authorization server the OIDC endpoint suites run against: two
/// tenants signing with keys of their own (acme with `rsa_a`, globex with
/// `rsa_b`), a public first-party client `app` and a confidential `svc`, a
/// user `alice` with a server-side session, and helpers for the code flow
/// and the token-side endpoints.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

String oidcPem(String name) =>
    File('test/fixtures/jwt/$name.pem').readAsStringSync();

/// Two tenants, each signing with a key of its own: acme with `rsa_a`,
/// globex with `rsa_b`.
class OidcTestIssuers implements TomOidcIssuerResolver {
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
      jwt.RSAPrivateKey(oidcPem('${name}_private')),
      jwt.JWTAlgorithm.RS256,
      RsaKeyHelper.parsePrivateKeyFromPem(oidcPem('rsa_a_private')),
      RsaKeyHelper.parsePublicKeyFromPem(oidcPem('rsa_a_public')),
    )..keyId = '${issuer.segment}-1';
  }

  @override
  Future<jwt.JWTKey?> verificationKeyFor(
    TomOidcIssuer issuer,
    String token,
  ) async {
    final kid = jwt.JWT.decode(token).header?['kid'];
    if (kid != '${issuer.segment}-1') return null;
    return jwt.RSAPublicKey(oidcPem('${keys[issuer.segment]!}_public'));
  }
}

const oidcVerifier = 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk';
const oidcRedirect = 'https://app.example.test/cb';
const oidcLoggedOut = 'https://app.example.test/bye?from=idp';

/// One suite's authorization server and its state, made again by [setUp].
class OidcFixture {
  late TomSessions sessions;
  late TomMemoryProtocolStateStore state;
  late TomMemoryOidcAuditSink events;
  late String parentSession;
  Set<String> exchangeActors = {'svc'};
  Duration grace = const Duration(seconds: 30);
  late TomAuthorizationServer server;

  TomAuthorizationServer build({
    TomSessions? withSessions,
    bool noSessions = false,
  }) => TomAuthorizationServer(
    issuers: OidcTestIssuers(),
    clients: TomMemoryOidcClientRegistry()
      ..register(
        TomOidcClient(
          clientId: 'app',
          authMethod: TomOidcClientAuthMethod.none,
          redirectUris: const [oidcRedirect],
          postLogoutRedirectUris: const [oidcLoggedOut],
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
          clientId: 'web',
          secretHash: TomOidcClient.hashSecret('web-secret'),
          redirectUris: const [oidcRedirect],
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
    claims: TomMapOidcClaimsProvider(const {
      'alice': {
        'name': 'Alice Example',
        'email': 'alice@example.test',
        'email_verified': true,
        'phone_number': '+49 30 1234567',
      },
    }),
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

  /// A fresh server, sessions and state, with alice's session in acme.
  Future<void> setUp() async {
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
  }

  Router routes([TomAuthorizationServer? using]) {
    final router = Router();
    (using ?? server).mountRoutes(router);
    return router;
  }

  Future<String> code({
    String scope = 'openid profile offline_access',
    TomAuthorizationServer? using,
    String client = 'app',
    String? address,
  }) async {
    final response = await routes(using).call(
      Request(
        'GET',
        Uri.parse('https://id.example.test/t/acme/authorize').replace(
          queryParameters: {
            'response_type': 'code',
            'client_id': client,
            'redirect_uri': oidcRedirect,
            'scope': scope,
            'state': 's',
            'nonce': 'n-1',
            'code_challenge': TomOidcTokenEndpoint.s256Challenge(oidcVerifier),
            'code_challenge_method': 'S256',
          },
        ),
        context: {
          if (address != null)
            TomClientAddress.connectionInfoKey: OidcTestConnection(address),
        },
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

  /// The Basic credentials of the confidential code-flow client `web`.
  String webBasic() => 'Basic ${base64.encode(utf8.encode('web:web-secret'))}';

  String svcBasic() => 'Basic ${base64.encode(utf8.encode('svc:svc-secret'))}';

  Map<String, String> codeForm(String code, {String client = 'app'}) => {
    'grant_type': 'authorization_code',
    'client_id': client,
    'code': code,
    'code_verifier': oidcVerifier,
    'redirect_uri': oidcRedirect,
  };

  Map<String, Object?> claims(String token, String tenant) =>
      (jwt.JWT
                  .verify(
                    token,
                    jwt.RSAPublicKey(
                      oidcPem('${OidcTestIssuers.keys[tenant]!}_public'),
                    ),
                    issuer: 'https://id.example.test/t/$tenant',
                  )
                  .payload
              as Map)
          .cast<String, Object?>();
}

/// A client connection from [address], as shelf's server adapter puts it
/// into a request's context.
class OidcTestConnection implements HttpConnectionInfo {
  /// A connection.
  OidcTestConnection(this.address);

  /// The client address.
  final String address;

  @override
  InternetAddress get remoteAddress => InternetAddress(address);

  @override
  int get remotePort => 40000;

  @override
  int get localPort => 443;
}
