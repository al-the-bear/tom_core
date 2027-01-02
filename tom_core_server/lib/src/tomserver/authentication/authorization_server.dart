/// The OAuth 2.0 / OpenID Connect authorization server as a protocol feature
/// of tom_core_server: each tenant's issuer `https://<host>/t/<segment>`, its
/// discovery document, its key set, and the endpoints built on the hooks of
/// `authorization_server_hooks.dart`.
///
/// ```dart
/// TomProtocolFeatures.install([
///   TomAuthorizationServer(
///     clients: registry,
///     userAuthentication: mySignIn,
///   ),
/// ]);
/// ```
///
/// It is off until installed. Installed, it mounts
/// `GET /t/<segment>/.well-known/openid-configuration` for every issuer
/// [TomOidcIssuerResolver] resolves; the key set is the tenant's, served by
/// `TomTenantJwksServer` at `/t/<segment>/.well-known/jwks.json`. Discovery
/// announces the endpoints under the issuer — `authorize`, `token`,
/// `userinfo`, `introspect`, `revoke`, `logout` ([TomAuthorizationServer.paths]).
///
/// The authorization endpoint (`GET` and `POST <issuer>/authorize`) runs the
/// authorization code flow with PKCE ([TomOidcAuthorizationEndpoint]): the
/// user signs in through [TomAuthorizationServer.userAuthentication],
/// consents through [TomAuthorizationServer.consentPrompt], and the code is
/// kept once in [TomAuthorizationServer.protocolState].
///
/// The token endpoint (`POST <issuer>/token`, [TomOidcTokenEndpoint])
/// answers the authorization code, refresh token, client credentials and
/// token exchange grants.
///
/// Clients authenticate at the token-side endpoints as they are registered
/// ([authenticateClient]): HTTP Basic (`client_secret_basic`), the form
/// (`client_secret_post`), or not at all for a public client (`none`). A
/// failure is `invalid_client`, `401` with `WWW-Authenticate: Basic`.
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../audit/audit_record.dart';
import '../endpoints/protocol_feature.dart';
import '../ratelimit/rate_limit.dart';
import '../ratelimit/rate_limit_operations.dart';
import 'authorization_endpoint.dart';
import 'authorization_server_hooks.dart';
import 'jwks_endpoint.dart';
import 'logout_endpoint.dart';
import 'protocol_state.dart';
import 'sessions.dart';
import 'token_endpoint.dart';
import 'token_status_endpoints.dart';
import 'request_authenticators.dart';

/// The authorization server; see the library documentation.
class TomAuthorizationServer extends TomProtocolFeature {
  /// The server over its hooks; each defaults to its reference
  /// implementation, the client registry to an empty one.
  TomAuthorizationServer({
    this.issuers = const TomTenantOidcIssuerResolver(),
    TomOidcClientRegistry? clients,
    this.userAuthentication,
    TomOidcConsentStore? consents,
    TomOidcClaimsProvider? claims,
    this.scopes = const TomDefaultOidcScopePolicy(),
    this.grants = const TomDefaultOidcGrantPolicy(),
    this.audit = const TomAuditTrailOidcAuditSink(),
    this.rateLimitClasses = const TomDefaultOidcRateLimitClasses(),
    this.consentPrompt,
    TomProtocolStateStore? protocolState,
    this.codeLifetime = const Duration(seconds: 60),
    TomSessions? sessions,
    this.accessTokenLifetime = const Duration(minutes: 5),
    this.idTokenLifetime = const Duration(minutes: 5),
    this.refreshReuseGrace = defaultRefreshReuseGrace,
    this.logoutPages = const TomDefaultOidcLogoutPages(),
  }) : _sessions = sessions,
       clients = clients ?? TomMemoryOidcClientRegistry(),
       consents = consents ?? TomMemoryOidcConsentStore(),
       claims = claims ?? TomMapOidcClaimsProvider(const {}),
       protocolState = protocolState ?? TomMemoryProtocolStateStore();

  /// The feature's name.
  static const String featureName = 'oidc-authorization-server';

  /// The paths of the endpoints under an issuer.
  static const Map<String, String> paths = {
    'discovery': '.well-known/openid-configuration',
    'jwks': '.well-known/jwks.json',
    'authorize': 'authorize',
    'token': 'token',
    'userinfo': 'userinfo',
    'introspect': 'introspect',
    'revoke': 'revoke',
    'logout': 'logout',
  };

  /// Which issuer a request names.
  final TomOidcIssuerResolver issuers;

  /// The registered clients.
  final TomOidcClientRegistry clients;

  /// Signs the user in for an authorization request; `null` until the
  /// authorization endpoint is used.
  final TomOidcUserAuthentication? userAuthentication;

  /// The users' consents.
  final TomOidcConsentStore consents;

  /// The claims per client.
  final TomOidcClaimsProvider claims;

  /// The scopes a client is granted and the audience of its tokens.
  final TomOidcScopePolicy scopes;

  /// The grants a client may use.
  final TomOidcGrantPolicy grants;

  /// Where the protocol events go.
  final TomOidcAuditSink audit;

  /// The rate-limit class of each endpoint.
  final TomOidcRateLimitClasses rateLimitClasses;

  /// Asks the user's consent for a third-party client; `null`: a consent the
  /// store lacks is answered `consent_required`.
  final TomOidcConsentPrompt? consentPrompt;

  /// Where authorization codes and the other one-time state are kept; one
  /// process's memory unless a shared store is given (a cluster needs
  /// `TomSqlProtocolStateStore`).
  final TomProtocolStateStore protocolState;

  /// How long an authorization code can be exchanged.
  final Duration codeLifetime;

  final TomSessions? _sessions;

  /// The sessions whose application sessions carry the clients' refresh
  /// tokens: the ones given, else the installed `TomSessions.current`;
  /// `null`: no client gets a refresh token.
  TomSessions? get sessions => _sessions ?? TomSessions.current;

  /// How long an access token lives.
  final Duration accessTokenLifetime;

  /// How long an ID token lives.
  final Duration idTokenLifetime;

  /// The reuse grace of an issuer's refresh tokens: how long after a
  /// rotation the rotated token may be presented once more (a concurrent
  /// refresh) and answered with the token it was rotated to, instead of
  /// ending the family. Clamped to 0 to 60 seconds; 0 has none.
  final Duration Function(TomOidcIssuer issuer) refreshReuseGrace;

  /// The default reuse grace: 30 seconds for every issuer.
  static Duration defaultRefreshReuseGrace(TomOidcIssuer issuer) =>
      const Duration(seconds: 30);

  /// The end-session endpoint's pages: the confirmation asked without an
  /// `id_token_hint`, and the signed-out page.
  final TomOidcLogoutPages logoutPages;

  @override
  String get name => featureName;

  @override
  void mountRoutes(Router router) {
    router.get(
      '/t/<segment>/${paths['discovery']}',
      (Request request, String segment) => discoveryResponse(segment),
    );
    router.get(
      '/t/<segment>/${paths['jwks']}',
      (Request request, String segment) => keySetResponse(segment),
    );
    router.post(
      '/t/<segment>/${paths['token']}',
      (Request request, String segment) =>
          TomOidcTokenEndpoint(this).handle(request, segment),
    );
    router.post(
      '/t/<segment>/${paths['introspect']}',
      (Request request, String segment) =>
          TomOidcIntrospectionEndpoint(this).handle(request, segment),
    );
    router.post(
      '/t/<segment>/${paths['revoke']}',
      (Request request, String segment) =>
          TomOidcRevocationEndpoint(this).handle(request, segment),
    );
    for (final method in ['GET', 'POST']) {
      router.add(
        method,
        '/t/<segment>/${paths['authorize']}',
        (Request request, String segment) =>
            TomOidcAuthorizationEndpoint(this).handle(request, segment),
      );
      router.add(
        method,
        '/t/<segment>/${paths['userinfo']}',
        (Request request, String segment) =>
            TomOidcUserinfoEndpoint(this).handle(request, segment),
      );
      router.add(
        method,
        '/t/<segment>/${paths['logout']}',
        (Request request, String segment) =>
            TomOidcLogoutEndpoint(this).handle(request, segment),
      );
    }
  }

  /// The Basic credentials of a client are the token endpoint's to read, not
  /// the framework's.
  @override
  List<TomRequestAuthenticator> get authenticators => const [
    _ClientCredentialsHeader(),
  ];

  static Map<String, Object?> _item(
    String operationId,
    String summary,
    Map<String, Object?> responses,
  ) => {
    'operationId': operationId,
    'summary': summary,
    'parameters': [
      {
        'name': 'segment',
        'in': 'path',
        'required': true,
        'schema': {'type': 'string'},
      },
    ],
    'responses': responses,
  };

  @override
  Map<String, Map<String, Object?>> get openApiPaths => {
    '/t/{segment}/${paths['userinfo']}': {
      for (final method in ['get', 'post'])
        method: _item(
          '${TomOidcOperations.userinfo}_$method',
          'The userinfo endpoint: the claims of the access token\'s user.',
          const {
            '200': {'description': 'The claims.'},
            '401': {'description': 'No token, or an invalid one.'},
            '403': {'description': 'The token lacks the openid scope.'},
            '404': {'description': 'No issuer at this path.'},
          },
        ),
    },
    '/t/{segment}/${paths['introspect']}': {
      'post': _item(
        TomOidcOperations.introspect,
        'Token introspection (RFC 7662).',
        const {
          '200': {'description': 'Whether the token is active, and what.'},
          '400': {'description': 'An RFC 6749 error.'},
          '401': {'description': 'invalid_client.'},
          '404': {'description': 'No issuer at this path.'},
        },
      ),
    },
    '/t/{segment}/${paths['revoke']}': {
      'post': _item(
        TomOidcOperations.revoke,
        'Token revocation (RFC 7009).',
        const {
          '200': {'description': 'Revoked, or nothing to revoke.'},
          '400': {'description': 'An RFC 6749 error.'},
          '401': {'description': 'invalid_client.'},
          '404': {'description': 'No issuer at this path.'},
        },
      ),
    },
    '/t/{segment}/${paths['logout']}': {
      for (final method in ['get', 'post'])
        method: _item(
          '${TomOidcOperations.logout}_$method',
          'RP-initiated logout: ends the user\'s session.',
          const {
            '200': {'description': 'The confirmation or signed-out page.'},
            '302': {'description': 'Back to the post-logout redirect URI.'},
            '400': {'description': 'An invalid hint or redirect URI.'},
            '404': {'description': 'No issuer at this path.'},
          },
        ),
    },
    '/t/{segment}/${paths['discovery']}': {
      'get': {
        'operationId': TomOidcOperations.discovery,
        'summary': 'The OpenID Connect discovery document of an issuer.',
        'parameters': [
          {
            'name': 'segment',
            'in': 'path',
            'required': true,
            'schema': {'type': 'string'},
          },
        ],
        'responses': {
          '200': {'description': 'The discovery document.'},
          '404': {'description': 'No issuer at this path.'},
        },
      },
    },
    '/t/{segment}/${paths['token']}': {
      'post': {
        'operationId': TomOidcOperations.token,
        'summary':
            'The token endpoint: authorization code, refresh token, client '
            'credentials and token exchange.',
        'parameters': [
          {
            'name': 'segment',
            'in': 'path',
            'required': true,
            'schema': {'type': 'string'},
          },
        ],
        'responses': {
          '200': {'description': 'The tokens.'},
          '400': {'description': 'An RFC 6749 error.'},
          '401': {'description': 'invalid_client.'},
          '404': {'description': 'No issuer at this path.'},
        },
      },
    },
    '/t/{segment}/${paths['authorize']}': {
      for (final method in ['get', 'post'])
        method: {
          'operationId': '${TomOidcOperations.authorize}_$method',
          'summary':
              'The authorization endpoint: the authorization code flow with '
              'PKCE (S256).',
          'parameters': [
            {
              'name': 'segment',
              'in': 'path',
              'required': true,
              'schema': {'type': 'string'},
            },
          ],
          'responses': {
            '302': {
              'description':
                  'Back to the client with a code or an error, or to the '
                  'sign-in or consent page.',
            },
            '400': {
              'description':
                  'No client, an unknown one, or an unregistered redirect '
                  'URI: an error page.',
            },
            '404': {'description': 'No issuer at this path.'},
          },
        },
    },
  };

  /// The discovery response of the issuer [segment] names: `404` for none.
  Future<Response> discoveryResponse(String segment) async {
    final refused = await rateLimited(TomOidcOperations.discovery);
    if (refused != null) return refused;
    final issuer = await issuers.resolve(segment);
    if (issuer == null) {
      return Response.notFound(
        'No issuer at this path.',
        headers: {'content-type': 'text/plain; charset=utf-8'},
      );
    }
    return Response.ok(
      jsonEncode(await discovery(issuer)),
      headers: {
        'content-type': 'application/json; charset=utf-8',
        'cache-control': 'public, max-age=300',
      },
    );
  }

  /// The JSON Web Key Set of the issuer at [segment] — the issuer hook's
  /// [TomOidcIssuerResolver.keySet], which its `jwks_uri` names — or 404.
  Future<Response> keySetResponse(String segment) async {
    final refused = await rateLimited(TomOidcOperations.discovery);
    if (refused != null) return refused;
    final issuer = await issuers.resolve(segment);
    if (issuer == null) {
      return Response.notFound(
        'No issuer at this path.',
        headers: {'content-type': 'text/plain; charset=utf-8'},
      );
    }
    return TomJwksServer.keySetResponse(await issuers.keySet(issuer));
  }

  /// [issuer]'s discovery document (OpenID Connect Discovery 1.0, section 3;
  /// RFC 8414).
  Future<Map<String, Object?>> discovery(TomOidcIssuer issuer) async {
    final keySet = await issuers.keySet(issuer);
    final algorithms = <String>{
      for (final key in (keySet['keys'] as List?) ?? const [])
        if (key is Map && key['alg'] is String) key['alg'] as String,
    };
    const authMethods = ['client_secret_basic', 'client_secret_post', 'none'];
    return {
      'issuer': issuer.issuer,
      'authorization_endpoint': issuer.endpoint(paths['authorize']!),
      'token_endpoint': issuer.endpoint(paths['token']!),
      'userinfo_endpoint': issuer.endpoint(paths['userinfo']!),
      'jwks_uri': issuer.endpoint(paths['jwks']!),
      'introspection_endpoint': issuer.endpoint(paths['introspect']!),
      'revocation_endpoint': issuer.endpoint(paths['revoke']!),
      'end_session_endpoint': issuer.endpoint(paths['logout']!),
      'scopes_supported': (scopes.supportedScopes.toList()..sort()),
      'response_types_supported': const ['code'],
      'response_modes_supported': const ['query'],
      'grant_types_supported': TomOidcGrantTypes.all,
      'subject_types_supported': const ['public'],
      'id_token_signing_alg_values_supported': algorithms.isEmpty
          ? const ['RS256']
          : (algorithms.toList()..sort()),
      'token_endpoint_auth_methods_supported': authMethods,
      'introspection_endpoint_auth_methods_supported': authMethods,
      'revocation_endpoint_auth_methods_supported': authMethods,
      'code_challenge_methods_supported': const ['S256'],
      'claims_supported': (claims.supportedClaims.toList()..sort()),
      'claims_parameter_supported': false,
      'request_parameter_supported': false,
      'request_uri_parameter_supported': false,
      'authorization_response_iss_parameter_supported': true,
    };
  }

  /// The client [request] authenticates as at [issuer], with the form
  /// parameters [form] (`client_id`, `client_secret`).
  ///
  /// The method is the one the client is registered with: HTTP Basic
  /// (`client_secret_basic`: `client_id` and secret form-encoded, then
  /// base64), the form (`client_secret_post`), or `none` — the `client_id`
  /// alone, for a public client. Throws [TomOidcError] `invalid_client` for
  /// an unknown client, a missing or wrong secret, or another method than
  /// the registered one, and `invalid_request` when the request uses two
  /// methods or names two clients. Each outcome is an audit event.
  Future<TomOidcClient> authenticateClient(
    TomOidcIssuer issuer,
    Request request,
    Map<String, String> form,
  ) async {
    try {
      final client = await _authenticateClient(issuer, request, form);
      await audit.record(
        TomOidcEvent(
          name: 'oidc.client.authenticated',
          issuer: issuer.issuer,
          clientId: client.clientId,
          detail: client.authMethod.wireName,
        ),
      );
      return client;
    } on TomOidcError catch (error) {
      await audit.record(
        TomOidcEvent(
          name: 'oidc.client.refused',
          issuer: issuer.issuer,
          clientId: form['client_id'],
          outcome: TomAuditOutcome.denied,
          detail: error.error,
        ),
      );
      rethrow;
    }
  }

  Future<TomOidcClient> _authenticateClient(
    TomOidcIssuer issuer,
    Request request,
    Map<String, String> form,
  ) async {
    TomOidcError refused(String why) =>
        TomOidcError.invalidClient(why, realm: issuer.issuer);
    final basic = basicCredentials(request.headers['authorization']);
    final postedSecret = form['client_secret'];
    if (basic != null && postedSecret != null) {
      throw TomOidcError.invalidRequest(
        'The client authenticated by more than one method.',
      );
    }
    final formId = form['client_id'];
    if (basic != null && formId != null && formId != basic.$1) {
      throw TomOidcError.invalidRequest('Two client ids were sent.');
    }
    final clientId = basic?.$1 ?? formId;
    if (clientId == null || clientId.isEmpty) {
      throw refused('The client did not identify itself.');
    }
    final client = await clients.client(issuer, clientId);
    if (client == null) throw refused('Unknown client.');
    final method = basic != null
        ? TomOidcClientAuthMethod.clientSecretBasic
        : postedSecret != null
        ? TomOidcClientAuthMethod.clientSecretPost
        : TomOidcClientAuthMethod.none;
    if (method != client.authMethod) {
      throw refused(
        'The client is registered to authenticate by '
        '${client.authMethod.wireName}.',
      );
    }
    final secret = basic?.$2 ?? postedSecret;
    if (method != TomOidcClientAuthMethod.none &&
        (secret == null || !client.verifySecret(secret))) {
      throw refused('The client secret is wrong.');
    }
    return client;
  }

  /// The client id and secret of an HTTP Basic `Authorization` header, or
  /// `null` when [header] is no Basic header. Each is form-encoded before the
  /// base64 (RFC 6749 § 2.3.1).
  ///
  /// Throws [TomOidcError] `invalid_request` for a Basic header that cannot
  /// be read.
  static (String, String)? basicCredentials(String? header) {
    if (header == null) return null;
    final space = header.indexOf(' ');
    if (space < 0 || header.substring(0, space).toLowerCase() != 'basic') {
      return null;
    }
    try {
      final decoded = utf8.decode(
        base64.decode(base64.normalize(header.substring(space + 1).trim())),
      );
      final colon = decoded.indexOf(':');
      if (colon < 0) {
        throw TomOidcError.invalidRequest('The Basic credentials lack a ":".');
      }
      return (
        Uri.decodeQueryComponent(decoded.substring(0, colon)),
        Uri.decodeQueryComponent(decoded.substring(colon + 1)),
      );
    } on FormatException {
      throw TomOidcError.invalidRequest('The Basic credentials are malformed.');
    }
  }

  /// The form parameters of [request] (`application/x-www-form-urlencoded`),
  /// each once.
  ///
  /// Throws [TomOidcError] `invalid_request` for another content type, a
  /// body that is no form, or a parameter sent twice (RFC 6749 § 3.1).
  static Future<Map<String, String>> readForm(Request request) async {
    final type = request.headers['content-type'] ?? '';
    if (!type.toLowerCase().startsWith('application/x-www-form-urlencoded')) {
      throw TomOidcError.invalidRequest(
        'The request must be application/x-www-form-urlencoded.',
      );
    }
    final body = await request.readAsString();
    final form = <String, String>{};
    try {
      for (final pair in body.split('&')) {
        if (pair.isEmpty) continue;
        final equals = pair.indexOf('=');
        final name = Uri.decodeQueryComponent(
          equals < 0 ? pair : pair.substring(0, equals),
        );
        final value = equals < 0
            ? ''
            : Uri.decodeQueryComponent(pair.substring(equals + 1));
        if (form.containsKey(name)) {
          throw TomOidcError.invalidRequest('The parameter $name is repeated.');
        }
        form[name] = value;
      }
    } on ArgumentError {
      throw TomOidcError.invalidRequest('The form is malformed.');
    }
    return form;
  }

  /// Serves one request of [operation] at the issuer [segment] names: the
  /// rate limit counted first, then [handler] with the issuer, in its
  /// tenant's context. No issuer at that path answers [notFound], or a plain
  /// `404`.
  Future<Response> atIssuer(
    String segment,
    String operation,
    Future<Response> Function(TomOidcIssuer issuer) handler, {
    Response Function()? notFound,
  }) async {
    final limited = await rateLimited(operation);
    if (limited != null) return limited;
    final issuer = await issuers.resolve(segment);
    if (issuer == null) {
      return notFound?.call() ??
          Response.notFound(
            'No issuer at this path.',
            headers: const {'content-type': 'text/plain; charset=utf-8'},
          );
    }
    final tenant = issuer.tenant;
    return tenant == null
        ? handler(issuer)
        : TomTenantContext.run(tenant, () => handler(issuer));
  }

  /// Counts [operation] in its rate-limit class ([rateLimitClasses]) with the
  /// installed rate limits, and answers the refusal — RFC 6749's `429` form
  /// — or `null` when it may go on (or no limits are installed).
  Future<Response?> rateLimited(String operation) async {
    final limits = TomRateLimits.current;
    final rateLimitClass = rateLimitClasses.classOf(operation);
    if (limits == null || rateLimitClass == null) return null;
    try {
      await limits.enforce(operation, rateLimitClass: rateLimitClass);
      return null;
    } on TomRateLimitedException catch (limited) {
      return Response(
        429,
        body: jsonEncode({
          'error': 'temporarily_unavailable',
          'error_description': 'Too many requests.',
        }),
        headers: {
          'content-type': 'application/json; charset=utf-8',
          'retry-after': '${limited.retryAfter}',
          'cache-control': 'no-store',
        },
      );
    }
  }
}

/// Claims the `Basic` scheme for the authorization server: the token-side
/// endpoints read a client's credentials themselves ([TomAuthorizationServer
/// .authenticateClient]), so the framework leaves the header unread.
class _ClientCredentialsHeader extends TomRequestAuthenticator {
  const _ClientCredentialsHeader();

  @override
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  ) async => null;

  @override
  bool readsAuthorizationScheme(String scheme) =>
      scheme.toLowerCase() == 'basic';
}
