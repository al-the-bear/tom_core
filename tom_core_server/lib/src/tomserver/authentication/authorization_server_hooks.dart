/// The hooks of the OAuth 2.0 / OpenID Connect authorization server
/// ([TomAuthorizationServer]): what an installation plugs in to decide who its
/// issuers, clients, users, consents, claims, scopes and grants are, where its
/// protocol events go and which rate-limit classes its endpoints count in.
///
/// Every hook is an interface with a reference implementation the samples use:
///
/// | Hook | Decides | Reference implementation |
/// | --- | --- | --- |
/// | [TomOidcIssuerResolver] | the issuer a request's `/t/<segment>` path names, and its keys | [TomTenantOidcIssuerResolver], over `TomTenantIssuers` |
/// | [TomOidcClientRegistry] | the registered clients | [TomMemoryOidcClientRegistry] |
/// | [TomOidcUserAuthentication] | signing the user in or up, with `amr`, `acr`, `auth_time` and the session | [TomFixedOidcUserAuthentication], [TomCallbackOidcUserAuthentication] |
/// | [TomOidcConsentStore] | the scopes a user consented to per client | [TomMemoryOidcConsentStore] |
/// | [TomOidcClaimsProvider] | the claims of the ID token, the access token and userinfo, per client | [TomMapOidcClaimsProvider] |
/// | [TomOidcScopePolicy] | the scopes a client may be granted and the audience of its tokens | [TomDefaultOidcScopePolicy] |
/// | [TomOidcGrantPolicy] | the grants a client may use, refresh tokens, token exchange | [TomDefaultOidcGrantPolicy] |
/// | [TomOidcAuditSink] | where each protocol event goes | [TomAuditTrailOidcAuditSink], [TomMemoryOidcAuditSink] |
/// | [TomOidcRateLimitClasses] | the rate-limit class of each endpoint | [TomDefaultOidcRateLimitClasses] |
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../audit/audit_record.dart';
import '../audit/audit_trail.dart';
import '../little_things/server_exception.dart';
import '../ratelimit/rate_limit_operations.dart';
import 'tenant_issuers.dart';

// ---------------------------------------------------------------------------
// Errors
// ---------------------------------------------------------------------------

/// An OAuth 2.0 error response (RFC 6749 § 5.2, § 4.1.2.1): the [error] code,
/// its [description], the HTTP [status] and the [headers] it is answered
/// with. Never sent to a client as
/// a framework error: [toResponse] answers it in the protocol's own form.
class TomOidcError extends TomServerException {
  TomOidcError._(
    String key,
    this.error,
    this.description, {
    this.status = 400,
    this.headers = const {},
  }) : super(
         key,
         description,
         parameters: {'error': error},
         clientThrow: false,
       );

  /// `invalid_request`: a parameter is missing, repeated or malformed.
  TomOidcError.invalidRequest(String description)
    : this._('oidc.invalid_request', 'invalid_request', description);

  /// `invalid_client`: the client is unknown, did not authenticate, or
  /// authenticated by a method or secret it is not registered with. `401`
  /// with `WWW-Authenticate: Basic` naming [realm].
  TomOidcError.invalidClient(String description, {required String realm})
    : this._(
        'oidc.invalid_client',
        'invalid_client',
        description,
        status: 401,
        headers: {'www-authenticate': 'Basic realm="$realm"'},
      );

  /// `invalid_grant`: the grant (a code, a refresh token) is invalid,
  /// expired, revoked or another client's.
  TomOidcError.invalidGrant(String description)
    : this._('oidc.invalid_grant', 'invalid_grant', description);

  /// `unauthorized_client`: the client may not use this grant.
  TomOidcError.unauthorizedClient(String description)
    : this._('oidc.unauthorized_client', 'unauthorized_client', description);

  /// `unsupported_grant_type`: the server does not know the grant.
  TomOidcError.unsupportedGrantType(String description)
    : this._(
        'oidc.unsupported_grant_type',
        'unsupported_grant_type',
        description,
      );

  /// `invalid_scope`: a requested scope is unknown or not the client's.
  TomOidcError.invalidScope(String description)
    : this._('oidc.invalid_scope', 'invalid_scope', description);

  /// `access_denied`: the user or a policy refused.
  TomOidcError.accessDenied(String description)
    : this._('oidc.access_denied', 'access_denied', description, status: 403);

  /// `server_error`: the server cannot answer, e.g. an issuer without a
  /// signing key; `500`.
  TomOidcError.serverError(String description)
    : this._('oidc.server_error', 'server_error', description, status: 500);

  /// `unsupported_response_type`: an authorization request for a response
  /// type other than `code`.
  TomOidcError.unsupportedResponseType(String description)
    : this._(
        'oidc.unsupported_response_type',
        'unsupported_response_type',
        description,
      );

  /// The RFC 6749 error code.
  final String error;

  /// The `error_description` the client receives — the protocol's own
  /// message, meant for the client, unlike a framework error's.
  final String description;

  /// The HTTP status it is answered with.
  final int status;

  /// Headers it is answered with (`WWW-Authenticate` for `invalid_client`).
  final Map<String, String> headers;

  /// The error as RFC 6749 § 5.2 answers it: JSON `{error,
  /// error_description}`, not cached.
  Response toResponse() => Response(
    status,
    body: jsonEncode({'error': error, 'error_description': description}),
    headers: {
      'content-type': 'application/json; charset=utf-8',
      'cache-control': 'no-store',
      'pragma': 'no-cache',
      ...headers,
    },
  );
}

// ---------------------------------------------------------------------------
// Issuers
// ---------------------------------------------------------------------------

/// One issuer of the authorization server: the [tenant] it serves (`null`:
/// the deployment), the path [segment] it is reached under (`/t/<segment>`)
/// and its [issuer] identifier, the URL every endpoint of it is under.
class TomOidcIssuer {
  /// An issuer.
  const TomOidcIssuer({
    required this.tenant,
    required this.segment,
    required this.issuer,
  });

  /// The tenant served, or `null` for the deployment.
  final String? tenant;

  /// The path segment after `/t/`.
  final String segment;

  /// The issuer identifier, e.g. `https://id.example.com/t/acme`.
  final String issuer;

  /// The URL of the endpoint at [path] under the issuer.
  String endpoint(String path) =>
      '${issuer.endsWith('/') ? issuer.substring(0, issuer.length - 1) : issuer}/$path';

  @override
  String toString() => 'TomOidcIssuer($issuer)';
}

/// Which issuer a request's `/t/<segment>` path names, and its keys.
abstract interface class TomOidcIssuerResolver {
  /// The issuer [segment] names, or `null` when none does (the request is
  /// answered `404`).
  Future<TomOidcIssuer?> resolve(String segment);

  /// [issuer]'s JSON Web Key Set, whose keys' `alg` values discovery
  /// announces.
  Future<Map<String, Object?>> keySet(TomOidcIssuer issuer);

  /// How [issuer] signs its tokens: its active key.
  ///
  /// Throws [TomOidcError] `server_error` when it has none.
  Future<TomJwtConfiguration> signingFor(TomOidcIssuer issuer);

  /// The key that verifies [token] as one of [issuer]'s — the key its `kid`
  /// names among [issuer]'s keys — or `null` when [issuer] holds none.
  Future<jwt.JWTKey?> verificationKeyFor(TomOidcIssuer issuer, String token);
}

/// The reference [TomOidcIssuerResolver]: each tenant's issuer of the
/// installed `TomTenantIssuers` (or [issuers]), whose path must be
/// `/t/<segment>` so that its endpoints and its key set (served at
/// `<issuer>/.well-known/jwks.json` by `TomTenantJwksServer`) are under it.
/// A tenant whose issuer has another path, or none, is no issuer of the
/// authorization server.
class TomTenantOidcIssuerResolver implements TomOidcIssuerResolver {
  /// The resolver over [issuers], or the installed ones.
  const TomTenantOidcIssuerResolver([this.issuers]);

  /// The issuers used; `null` reads `TomTenantIssuers.current` at each call.
  final TomTenantIssuers? issuers;

  TomTenantIssuers? get _issuers => issuers ?? TomTenantIssuers.current;

  @override
  Future<TomOidcIssuer?> resolve(String segment) async {
    final issuers = _issuers;
    final tenant = issuers?.tenantOfSegment(segment);
    if (issuers == null || tenant == null) return null;
    final issuer = issuers.issuerFor(tenant);
    if (issuer == null) return null;
    final path = Uri.tryParse(issuer)?.path ?? '';
    if (path != '/t/$segment' && path != '/t/$segment/') return null;
    return TomOidcIssuer(tenant: tenant, segment: segment, issuer: issuer);
  }

  @override
  Future<Map<String, Object?>> keySet(TomOidcIssuer issuer) async {
    final issuers = _issuers;
    final tenant = issuer.tenant;
    if (issuers == null || tenant == null) return const {'keys': []};
    return issuers.jwksFor(tenant);
  }

  /// The tenant's signing of `TomTenantIssuers.signingFor`; a tenant issued
  /// the deployment's tokens (no key of its own) is `server_error`: the
  /// authorization server signs only with the tenant's own key.
  @override
  Future<TomJwtConfiguration> signingFor(TomOidcIssuer issuer) async {
    final issuers = _issuers;
    final tenant = issuer.tenant;
    final signing = issuers == null || tenant == null
        ? null
        : await issuers.signingFor(tenant);
    if (signing == null) {
      throw TomOidcError.serverError('The issuer has no signing key.');
    }
    return signing.configuration;
  }

  /// The tenant's key the token's `kid` names, read through
  /// `TomTenantIssuers.prepare` (a key the cache lacks reads the store).
  @override
  Future<jwt.JWTKey?> verificationKeyFor(
    TomOidcIssuer issuer,
    String token,
  ) async {
    final issuers = _issuers;
    final tenant = issuer.tenant;
    if (issuers == null || tenant == null) return null;
    await issuers.prepare(token);
    final String? keyId;
    try {
      keyId = jwt.JWT.decode(token).header?['kid'] as String?;
    } on jwt.JWTException {
      return null;
    }
    if (keyId == null) return null;
    return issuers.cachedKey(tenant, keyId)?.verificationKey;
  }
}

// ---------------------------------------------------------------------------
// Clients
// ---------------------------------------------------------------------------

/// How a client authenticates at the token-side endpoints (RFC 7591 §
/// 2 `token_endpoint_auth_method`).
enum TomOidcClientAuthMethod {
  /// HTTP Basic with the client id and secret.
  clientSecretBasic('client_secret_basic'),

  /// The client id and secret in the form body.
  clientSecretPost('client_secret_post'),

  /// No authentication: a public client, which sends its `client_id` and
  /// proves itself with PKCE.
  none('none');

  const TomOidcClientAuthMethod(this.wireName);

  /// The name RFC 7591 and discovery use.
  final String wireName;
}

/// The grant types the authorization server knows.
abstract final class TomOidcGrantTypes {
  /// The authorization code grant (RFC 6749 § 4.1).
  static const String authorizationCode = 'authorization_code';

  /// The refresh token grant (RFC 6749 § 6).
  static const String refreshToken = 'refresh_token';

  /// The client credentials grant (RFC 6749 § 4.4).
  static const String clientCredentials = 'client_credentials';

  /// Token exchange (RFC 8693).
  static const String tokenExchange =
      'urn:ietf:params:oauth:grant-type:token-exchange';

  /// Every grant type, in the order discovery announces them.
  static const List<String> all = [
    authorizationCode,
    refreshToken,
    clientCredentials,
    tokenExchange,
  ];
}

/// A registered client.
///
/// Its secret is kept only as [secretHash] ([hashSecret]): a client secret is
/// random ([generateSecret]), so one SHA-256 is enough to keep it from being
/// read out of the registry, and [verifySecret] compares in constant time.
class TomOidcClient {
  /// A client.
  TomOidcClient({
    required this.clientId,
    this.name,
    this.redirectUris = const [],
    this.postLogoutRedirectUris = const [],
    this.grantTypes = const {TomOidcGrantTypes.authorizationCode},
    this.scopes = const {'openid'},
    this.authMethod = TomOidcClientAuthMethod.clientSecretBasic,
    this.secretHash,
    this.firstParty = false,
  });

  /// The client id.
  final String clientId;

  /// Its display name, for the consent page.
  final String? name;

  /// The redirect URIs an authorization request may name, matched exactly.
  final List<String> redirectUris;

  /// The URIs an RP-initiated logout may redirect to, matched exactly.
  final List<String> postLogoutRedirectUris;

  /// The grant types it may use ([TomOidcGrantTypes]).
  final Set<String> grantTypes;

  /// The scopes it may be granted.
  final Set<String> scopes;

  /// How it authenticates at the token-side endpoints.
  final TomOidcClientAuthMethod authMethod;

  /// The hash of its secret ([hashSecret]); `null` for a public client. A
  /// confidential client without one never authenticates.
  final String? secretHash;

  /// Whether it is the installation's own application: no consent is asked.
  final bool firstParty;

  /// Whether it is a public client (no secret).
  bool get isPublic => authMethod == TomOidcClientAuthMethod.none;

  /// Whether [uri] is one of [redirectUris], exactly.
  bool allowsRedirectUri(String uri) => redirectUris.contains(uri);

  /// Whether [uri] is one of [postLogoutRedirectUris], exactly.
  bool allowsPostLogoutRedirectUri(String uri) =>
      postLogoutRedirectUris.contains(uri);

  /// Whether [secret] is this client's secret.
  bool verifySecret(String secret) {
    final stored = secretHash;
    if (stored == null) return false;
    final presented = hashSecret(secret);
    if (presented.length != stored.length) return false;
    var difference = 0;
    for (var i = 0; i < stored.length; i++) {
      difference |= stored.codeUnitAt(i) ^ presented.codeUnitAt(i);
    }
    return difference == 0;
  }

  /// The hash [secretHash] keeps for [secret]: `sha256:` and the base64url
  /// SHA-256 of its UTF-8 bytes.
  static String hashSecret(String secret) =>
      'sha256:${base64Url.encode(crypto.sha256.convert(utf8.encode(secret)).bytes).replaceAll('=', '')}';

  /// A new random client secret: 32 bytes, base64url.
  static String generateSecret() {
    final random = Random.secure();
    return base64Url
        .encode(List<int>.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
  }
}

/// The registered clients of each issuer.
abstract interface class TomOidcClientRegistry {
  /// The client [clientId] of [issuer], or `null` for none.
  Future<TomOidcClient?> client(TomOidcIssuer issuer, String clientId);
}

/// The reference [TomOidcClientRegistry], in memory: clients per tenant.
class TomMemoryOidcClientRegistry implements TomOidcClientRegistry {
  final Map<String, Map<String, TomOidcClient>> _clients = {};

  /// Registers [client] for [tenant] (`null`: the deployment's issuer),
  /// replacing one with its id.
  void register(TomOidcClient client, {String? tenant}) =>
      (_clients[tenant ?? ''] ??= {})[client.clientId] = client;

  /// Removes client [clientId] of [tenant].
  void remove(String clientId, {String? tenant}) =>
      _clients[tenant ?? '']?.remove(clientId);

  @override
  Future<TomOidcClient?> client(TomOidcIssuer issuer, String clientId) async =>
      _clients[issuer.tenant ?? '']?[clientId];
}

// ---------------------------------------------------------------------------
// User authentication
// ---------------------------------------------------------------------------

/// What an authorization request asks of the user's sign-in: [prompt]
/// (`login`, `none`, `consent`), [maxAge], [acrValues] (a step-up where the
/// session's `acr` is below them) and [loginHint].
class TomOidcAuthenticationRequest {
  /// A request.
  const TomOidcAuthenticationRequest({
    required this.issuer,
    required this.client,
    required this.request,
    this.prompt = const {},
    this.maxAge,
    this.acrValues = const [],
    this.loginHint,
    this.forceSignIn = false,
  });

  /// The issuer asked.
  final TomOidcIssuer issuer;

  /// The client the user signs in for.
  final TomOidcClient client;

  /// The HTTP request (its cookies carry the user's session).
  final Request request;

  /// The `prompt` values.
  final Set<String> prompt;

  /// `max_age`: a sign-in older than it is redone.
  final Duration? maxAge;

  /// `acr_values`, in preference order.
  final List<String> acrValues;

  /// `login_hint`.
  final String? loginHint;

  /// Whether the user must sign in afresh, an existing session not counting:
  /// `prompt=login`, or a session older than [maxAge] the server asks
  /// again for.
  final bool forceSignIn;
}

/// The signed-in user an interaction answers: [subject], how they signed in
/// ([amr], [acr]), when ([authTime]) and in which session ([sessionId]).
class TomOidcAuthenticatedUser {
  /// A signed-in user.
  const TomOidcAuthenticatedUser({
    required this.subject,
    required this.authTime,
    this.amr = const [],
    this.acr,
    this.sessionId,
  });

  /// The `sub` claim.
  final String subject;

  /// The `auth_time`.
  final DateTime authTime;

  /// The `amr` values.
  final List<String> amr;

  /// The `acr` value.
  final String? acr;

  /// The session id (`sid`).
  final String? sessionId;
}

/// The outcome of a [TomOidcUserAuthentication]: [TomOidcSignedIn],
/// [TomOidcInteractionRequired] or [TomOidcInteractionRefused].
sealed class TomOidcInteraction {
  const TomOidcInteraction();
}

/// The user is signed in.
final class TomOidcSignedIn extends TomOidcInteraction {
  /// Signed in as [user].
  const TomOidcSignedIn(this.user);

  /// The user.
  final TomOidcAuthenticatedUser user;
}

/// The user must interact first: [response] (a sign-in or step-up page, a
/// redirect to one) is answered, and the authorization request is resumed
/// afterwards.
final class TomOidcInteractionRequired extends TomOidcInteraction {
  /// Answer [response].
  const TomOidcInteractionRequired(this.response);

  /// The page or redirect.
  final Response response;
}

/// The user cannot be signed in without interaction where none is allowed
/// (`login_required`, `interaction_required`) or was refused
/// (`access_denied`): [error] goes back to the client.
final class TomOidcInteractionRefused extends TomOidcInteraction {
  /// Refused with [error].
  const TomOidcInteractionRefused(this.error, [this.description]);

  /// The OAuth or OpenID Connect error code.
  final String error;

  /// Its description.
  final String? description;
}

/// Signs the user in, or up, for an authorization request.
abstract interface class TomOidcUserAuthentication {
  /// The user [request] is for, or what must happen first.
  Future<TomOidcInteraction> authenticate(TomOidcAuthenticationRequest request);
}

/// A reference [TomOidcUserAuthentication] that signs every request in as
/// [user] — for tests and samples run without a sign-in page. With
/// `prompt=none` it signs in all the same.
class TomFixedOidcUserAuthentication implements TomOidcUserAuthentication {
  /// Signs everyone in as [user].
  const TomFixedOidcUserAuthentication(this.user);

  /// The user.
  final TomOidcAuthenticatedUser user;

  @override
  Future<TomOidcInteraction> authenticate(
    TomOidcAuthenticationRequest request,
  ) async => TomOidcSignedIn(user);
}

/// The application's sign-in for an authorization request, as
/// [TomCallbackOidcUserAuthentication] calls it.
typedef TomOidcSignIn =
    Future<TomOidcInteraction> Function(TomOidcAuthenticationRequest request);

/// A reference [TomOidcUserAuthentication] answering through [callback]: the
/// application's own sign-in (a session cookie of `TomSessionCookie`, a page
/// of its own).
class TomCallbackOidcUserAuthentication implements TomOidcUserAuthentication {
  /// Asks [callback].
  const TomCallbackOidcUserAuthentication(this.callback);

  /// The application's sign-in.
  final TomOidcSignIn callback;

  @override
  Future<TomOidcInteraction> authenticate(
    TomOidcAuthenticationRequest request,
  ) => callback(request);
}

// ---------------------------------------------------------------------------
// Consent
// ---------------------------------------------------------------------------

/// The scopes each user consented to per client and issuer, with when each
/// was consented to, and the tenant's consent period.
///
/// A consent holds for the issuer's tenant's consent period
/// ([consentPeriod]) from when it was given; past it the scope is no longer
/// granted ([TomOidcConsents.granted]) and the next authorization asks for it
/// again. Consenting again renews it.
abstract interface class TomOidcConsentStore {
  /// The scopes [subject] consented to for [clientId] at [issuer], each with
  /// when it was last consented to — also those past the consent period.
  Future<Map<String, DateTime>> consents(
    TomOidcIssuer issuer,
    String subject,
    String clientId,
  );

  /// Records [subject]'s consent to [scopes] for [clientId] at [at] (default:
  /// the clock's time), added to what was granted; a scope consented to again
  /// is renewed.
  Future<void> grant(
    TomOidcIssuer issuer,
    String subject,
    String clientId,
    Set<String> scopes, {
    DateTime? at,
  });

  /// Withdraws [subject]'s consent for [clientId].
  Future<void> revoke(TomOidcIssuer issuer, String subject, String clientId);

  /// How long a consent holds at [issuer] — the setting of its tenant — or
  /// `null` when consents do not expire.
  Future<Duration?> consentPeriod(TomOidcIssuer issuer);
}

/// The consents in force.
extension TomOidcConsents on TomOidcConsentStore {
  /// The scopes [subject] consented to for [clientId] at [issuer] that are
  /// still inside the tenant's consent period as of [now] (default: the
  /// clock's time).
  Future<Set<String>> granted(
    TomOidcIssuer issuer,
    String subject,
    String clientId, {
    DateTime? now,
  }) async {
    final period = await consentPeriod(issuer);
    final at = (now ?? tomNow()).toUtc();
    return Set.unmodifiable({
      for (final MapEntry(key: scope, value: given) in (await consents(
        issuer,
        subject,
        clientId,
      )).entries)
        if (period == null || at.isBefore(given.toUtc().add(period))) scope,
    });
  }
}

/// The reference [TomOidcConsentStore], in memory. The consent period of a
/// tenant is [periodOf]'s answer (by default none: consents do not expire).
class TomMemoryOidcConsentStore implements TomOidcConsentStore {
  /// A store whose consent periods [periodOf] answers per issuer.
  TomMemoryOidcConsentStore({this.periodOf});

  /// The consent period of an issuer's tenant, or `null` for none.
  final Duration? Function(TomOidcIssuer issuer)? periodOf;

  final Map<String, Map<String, DateTime>> _consents = {};

  static String _key(TomOidcIssuer issuer, String subject, String clientId) =>
      '${issuer.issuer}\u0000$subject\u0000$clientId';

  @override
  Future<Map<String, DateTime>> consents(
    TomOidcIssuer issuer,
    String subject,
    String clientId,
  ) async => Map.unmodifiable(
    _consents[_key(issuer, subject, clientId)] ?? const <String, DateTime>{},
  );

  @override
  Future<void> grant(
    TomOidcIssuer issuer,
    String subject,
    String clientId,
    Set<String> scopes, {
    DateTime? at,
  }) async {
    final given = (at ?? tomNow()).toUtc();
    final entry = _consents[_key(issuer, subject, clientId)] ??= {};
    for (final scope in scopes) {
      entry[scope] = given;
    }
  }

  @override
  Future<void> revoke(
    TomOidcIssuer issuer,
    String subject,
    String clientId,
  ) async => _consents.remove(_key(issuer, subject, clientId));

  @override
  Future<Duration?> consentPeriod(TomOidcIssuer issuer) async =>
      periodOf?.call(issuer);
}

/// What a consent prompt is asked: [user]'s consent to [scopes] for
/// [client] at [issuer], the scopes they already consented to in [granted].
class TomOidcConsentRequest {
  /// A request.
  const TomOidcConsentRequest({
    required this.issuer,
    required this.client,
    required this.user,
    required this.scopes,
    required this.granted,
    required this.request,
  });

  /// The issuer.
  final TomOidcIssuer issuer;

  /// The client asking.
  final TomOidcClient client;

  /// The signed-in user.
  final TomOidcAuthenticatedUser user;

  /// The scopes the client asks for.
  final Set<String> scopes;

  /// The scopes the user consented to before.
  final Set<String> granted;

  /// The HTTP request.
  final Request request;
}

/// The outcome of a [TomOidcConsentPrompt]: [TomOidcConsentGiven],
/// [TomOidcConsentInteraction] or [TomOidcConsentDenied].
sealed class TomOidcConsentAnswer {
  const TomOidcConsentAnswer();
}

/// The user consented to [scopes]; the authorization grants them.
final class TomOidcConsentGiven extends TomOidcConsentAnswer {
  /// Consent to [scopes].
  const TomOidcConsentGiven(this.scopes);

  /// The scopes consented to.
  final Set<String> scopes;
}

/// The user is asked first: [response] (the consent page) is answered, and
/// the authorization request is resumed afterwards.
final class TomOidcConsentInteraction extends TomOidcConsentAnswer {
  /// Answer [response].
  const TomOidcConsentInteraction(this.response);

  /// The consent page or a redirect to it.
  final Response response;
}

/// The user refused: the client receives `access_denied`.
final class TomOidcConsentDenied extends TomOidcConsentAnswer {
  /// Refused.
  const TomOidcConsentDenied();
}

/// Asks the user's consent for the scopes a client asks for that the consent
/// store does not hold yet.
abstract interface class TomOidcConsentPrompt {
  /// The user's answer to [request].
  Future<TomOidcConsentAnswer> askConsent(TomOidcConsentRequest request);
}

/// A reference [TomOidcConsentPrompt] that consents to every scope asked for
/// — for tests and samples run without a consent page.
class TomAutoOidcConsentPrompt implements TomOidcConsentPrompt {
  /// The prompt.
  const TomAutoOidcConsentPrompt();

  @override
  Future<TomOidcConsentAnswer> askConsent(
    TomOidcConsentRequest request,
  ) async => TomOidcConsentGiven(request.scopes);
}

/// The application's consent page for a consent request, as
/// [TomCallbackOidcConsentPrompt] calls it.
typedef TomOidcAskConsent =
    Future<TomOidcConsentAnswer> Function(TomOidcConsentRequest request);

/// A reference [TomOidcConsentPrompt] answering through [callback]: the
/// application's own consent page.
class TomCallbackOidcConsentPrompt implements TomOidcConsentPrompt {
  /// Asks [callback].
  const TomCallbackOidcConsentPrompt(this.callback);

  /// The application's consent page.
  final TomOidcAskConsent callback;

  @override
  Future<TomOidcConsentAnswer> askConsent(TomOidcConsentRequest request) =>
      callback(request);
}

// ---------------------------------------------------------------------------
// Claims
// ---------------------------------------------------------------------------

/// What claims are asked for: [subject]'s, for [client], under the granted
/// [scopes], at [issuer].
class TomOidcClaimsRequest {
  /// A request.
  const TomOidcClaimsRequest({
    required this.issuer,
    required this.client,
    required this.subject,
    required this.scopes,
  });

  /// The issuer.
  final TomOidcIssuer issuer;

  /// The client the token is for.
  final TomOidcClient client;

  /// The `sub`.
  final String subject;

  /// The granted scopes.
  final Set<String> scopes;
}

/// The claims of the ID token, the access token and userinfo, per client.
/// The protocol claims (`iss`, `sub`, `aud`, `exp`, `iat`, `nonce`,
/// `auth_time`, `acr`, `amr`, `sid`) are the server's; a provider adds the
/// user's.
abstract interface class TomOidcClaimsProvider {
  /// The claims names discovery announces as supported.
  Set<String> get supportedClaims;

  /// The user claims of the ID token.
  Future<Map<String, Object?>> idTokenClaims(TomOidcClaimsRequest request);

  /// The claims the access token carries beyond the protocol's.
  Future<Map<String, Object?>> accessTokenClaims(TomOidcClaimsRequest request);

  /// The userinfo claims (without `sub`, which the server adds).
  Future<Map<String, Object?>> userinfoClaims(TomOidcClaimsRequest request);
}

/// The reference [TomOidcClaimsProvider]: each subject's claims from a map,
/// released by the standard scopes (OpenID Connect Core 1.0, section 5.4) — `profile`
/// the profile claims, `email` `email` and `email_verified`, `phone`,
/// `address`. The ID token and userinfo carry the same claims; the access
/// token none beyond the protocol's.
class TomMapOidcClaimsProvider implements TomOidcClaimsProvider {
  /// Over [claimsOf], subject to claims.
  TomMapOidcClaimsProvider(this.claimsOf);

  /// The claims of each subject.
  final Map<String, Map<String, Object?>> claimsOf;

  /// The claims each standard scope releases.
  static const Map<String, List<String>> scopeClaims = {
    'profile': [
      'name',
      'family_name',
      'given_name',
      'middle_name',
      'nickname',
      'preferred_username',
      'profile',
      'picture',
      'website',
      'gender',
      'birthdate',
      'zoneinfo',
      'locale',
      'updated_at',
    ],
    'email': ['email', 'email_verified'],
    'phone': ['phone_number', 'phone_number_verified'],
    'address': ['address'],
  };

  @override
  Set<String> get supportedClaims => {
    'sub',
    'iss',
    'aud',
    'exp',
    'iat',
    'auth_time',
    'nonce',
    'acr',
    'amr',
    'sid',
    for (final names in scopeClaims.values) ...names,
  };

  Map<String, Object?> _released(TomOidcClaimsRequest request) {
    final claims = claimsOf[request.subject] ?? const {};
    return {
      for (final scope in request.scopes)
        for (final name in scopeClaims[scope] ?? const <String>[])
          if (claims.containsKey(name)) name: claims[name],
    };
  }

  @override
  Future<Map<String, Object?>> idTokenClaims(
    TomOidcClaimsRequest request,
  ) async => _released(request);

  @override
  Future<Map<String, Object?>> accessTokenClaims(
    TomOidcClaimsRequest request,
  ) async => const {};

  @override
  Future<Map<String, Object?>> userinfoClaims(
    TomOidcClaimsRequest request,
  ) async => _released(request);
}

// ---------------------------------------------------------------------------
// Scopes and audience
// ---------------------------------------------------------------------------

/// The scopes a client may be granted and the audience of its tokens.
abstract interface class TomOidcScopePolicy {
  /// The scopes discovery announces.
  Set<String> get supportedScopes;

  /// The scopes [client] is granted of [requested] at [issuer].
  ///
  /// Throws [TomOidcError] `invalid_scope` for a scope that is unknown or not
  /// the client's.
  Future<Set<String>> grantedScopes(
    TomOidcIssuer issuer,
    TomOidcClient client,
    Set<String> requested,
  );

  /// The `aud` of an access token for [client] with [scopes]; [resource] is
  /// the requested resource (RFC 8707) when one was named.
  Future<List<String>> audienceFor(
    TomOidcIssuer issuer,
    TomOidcClient client,
    Set<String> scopes, {
    String? resource,
  });
}

/// The reference [TomOidcScopePolicy]: the standard scopes plus [extraScopes];
/// a client is granted what it asked of its own [TomOidcClient.scopes], and
/// asking for anything else is `invalid_scope`; the audience is the client
/// itself, or the one [resource] asked for.
class TomDefaultOidcScopePolicy implements TomOidcScopePolicy {
  /// The policy, with [extraScopes] beside the standard ones.
  const TomDefaultOidcScopePolicy({this.extraScopes = const {}});

  /// The standard scopes.
  static const Set<String> standardScopes = {
    'openid',
    'profile',
    'email',
    'phone',
    'address',
    'offline_access',
  };

  /// The installation's own scopes.
  final Set<String> extraScopes;

  @override
  Set<String> get supportedScopes => {...standardScopes, ...extraScopes};

  @override
  Future<Set<String>> grantedScopes(
    TomOidcIssuer issuer,
    TomOidcClient client,
    Set<String> requested,
  ) async {
    final refused = requested.where(
      (scope) =>
          !supportedScopes.contains(scope) || !client.scopes.contains(scope),
    );
    if (refused.isNotEmpty) {
      throw TomOidcError.invalidScope(
        'The client may not be granted ${refused.join(' ')}.',
      );
    }
    return Set.unmodifiable(requested);
  }

  @override
  Future<List<String>> audienceFor(
    TomOidcIssuer issuer,
    TomOidcClient client,
    Set<String> scopes, {
    String? resource,
  }) async => [resource ?? client.clientId];
}

// ---------------------------------------------------------------------------
// Grants and token exchange
// ---------------------------------------------------------------------------

/// A token exchange asked for (RFC 8693): the [subject] the new token is for,
/// the [actor] acting for them (its `act` claim), the [audience] and
/// [scopes] asked for.
class TomOidcTokenExchange {
  /// An exchange.
  const TomOidcTokenExchange({
    required this.subject,
    this.actor,
    this.audience,
    this.scopes = const {},
  });

  /// The subject of the subject token.
  final String subject;

  /// The subject of the actor token, or `null` when none was presented.
  final String? actor;

  /// The audience asked for.
  final String? audience;

  /// The scopes asked for.
  final Set<String> scopes;
}

/// Which grants a client may use, when it gets a refresh token, and which
/// token exchanges are allowed.
abstract interface class TomOidcGrantPolicy {
  /// Whether [client] may use [grantType] at [issuer].
  Future<bool> mayUseGrant(
    TomOidcIssuer issuer,
    TomOidcClient client,
    String grantType,
  );

  /// Whether [client] is issued a refresh token with [scopes].
  Future<bool> mayIssueRefreshToken(
    TomOidcIssuer issuer,
    TomOidcClient client,
    Set<String> scopes,
  );

  /// Whether [client] may make [exchange] — e.g. only within an active
  /// delegation of the subject to the actor.
  Future<bool> mayExchange(
    TomOidcIssuer issuer,
    TomOidcClient client,
    TomOidcTokenExchange exchange,
  );
}

/// Whether [client] may make [exchange] at [issuer], as
/// [TomDefaultOidcGrantPolicy.exchangeAllowed] decides it.
typedef TomOidcExchangeDecision =
    Future<bool> Function(
      TomOidcIssuer issuer,
      TomOidcClient client,
      TomOidcTokenExchange exchange,
    );

/// The reference [TomOidcGrantPolicy]: a client uses the grants it is
/// registered with; it gets a refresh token when it may use that grant and
/// asked for `offline_access`, or is first-party; a token exchange is allowed
/// only where [exchangeAllowed] says so — by default never (closed).
class TomDefaultOidcGrantPolicy implements TomOidcGrantPolicy {
  /// The policy.
  const TomDefaultOidcGrantPolicy({this.exchangeAllowed});

  /// Decides a token exchange (a delegation lookup); `null` refuses all.
  final TomOidcExchangeDecision? exchangeAllowed;

  @override
  Future<bool> mayUseGrant(
    TomOidcIssuer issuer,
    TomOidcClient client,
    String grantType,
  ) async => client.grantTypes.contains(grantType);

  @override
  Future<bool> mayIssueRefreshToken(
    TomOidcIssuer issuer,
    TomOidcClient client,
    Set<String> scopes,
  ) async =>
      client.grantTypes.contains(TomOidcGrantTypes.refreshToken) &&
      (scopes.contains('offline_access') || client.firstParty);

  @override
  Future<bool> mayExchange(
    TomOidcIssuer issuer,
    TomOidcClient client,
    TomOidcTokenExchange exchange,
  ) async =>
      client.grantTypes.contains(TomOidcGrantTypes.tokenExchange) &&
      (await exchangeAllowed?.call(issuer, client, exchange) ?? false);
}

// ---------------------------------------------------------------------------
// Audit events
// ---------------------------------------------------------------------------

/// One protocol event: [name] (`oidc.client.authenticated`,
/// `oidc.client.refused`, `oidc.token.issued`, `oidc.refresh.reused`, ...),
/// at [issuer], for [clientId] and [subject], with its [outcome] (succeeded, failed, denied) and
/// [detail].
class TomOidcEvent {
  /// An event.
  TomOidcEvent({
    required this.name,
    required this.issuer,
    this.clientId,
    this.subject,
    this.outcome = TomAuditOutcome.succeeded,
    this.detail,
    DateTime? at,
  }) : at = at ?? tomNow();

  /// What happened.
  final String name;

  /// The issuer.
  final String issuer;

  /// The client, when known.
  final String? clientId;

  /// The user, when known.
  final String? subject;

  /// Succeeded, failed or denied.
  final TomAuditOutcome outcome;

  /// A short detail (never a secret or token).
  final String? detail;

  /// When.
  final DateTime at;
}

/// Where the authorization server's protocol events go.
abstract interface class TomOidcAuditSink {
  /// Records [event].
  Future<void> record(TomOidcEvent event);
}

/// The reference [TomOidcAuditSink]: each event an entry of the audit trail
/// (`TomAuditTrail.recordAction`, action `execute`, target the event's name,
/// target key the client).
class TomAuditTrailOidcAuditSink implements TomOidcAuditSink {
  /// The sink.
  const TomAuditTrailOidcAuditSink();

  @override
  Future<void> record(TomOidcEvent event) => TomAuditTrail.recordAction(
    action: TomAuditAction.execute,
    target: event.name,
    targetKey: event.clientId,
    outcome: event.outcome,
    detail: [
      'issuer ${event.issuer}',
      if (event.subject != null) 'subject ${event.subject}',
      if (event.detail != null) event.detail!,
    ].join('; '),
  );
}

/// A [TomOidcAuditSink] keeping the events in [events], for tests.
class TomMemoryOidcAuditSink implements TomOidcAuditSink {
  /// The events recorded, oldest first.
  final List<TomOidcEvent> events = [];

  @override
  Future<void> record(TomOidcEvent event) async => events.add(event);
}

// ---------------------------------------------------------------------------
// Rate-limit classes
// ---------------------------------------------------------------------------

/// The operation names the authorization server's endpoints count as.
abstract final class TomOidcOperations {
  /// The discovery document.
  static const String discovery = 'oidcDiscovery';

  /// The authorization endpoint.
  static const String authorize = 'oidcAuthorize';

  /// The token endpoint.
  static const String token = 'oidcToken';

  /// The userinfo endpoint.
  static const String userinfo = 'oidcUserinfo';

  /// The introspection endpoint.
  static const String introspect = 'oidcIntrospect';

  /// The revocation endpoint.
  static const String revoke = 'oidcRevoke';

  /// The end-session (logout) endpoint.
  static const String logout = 'oidcLogout';

  /// Every operation.
  static const List<String> all = [
    discovery,
    authorize,
    token,
    userinfo,
    introspect,
    revoke,
    logout,
  ];
}

/// The rate-limit class each endpoint of the authorization server counts in.
abstract interface class TomOidcRateLimitClasses {
  /// The class [operation] ([TomOidcOperations]) counts in, or `null` for
  /// none.
  String? classOf(String operation);
}

/// The reference [TomOidcRateLimitClasses]: authorize, token and logout in
/// [authenticationClass], userinfo, introspection and revocation in
/// [authorizationClass], discovery in none.
class TomDefaultOidcRateLimitClasses implements TomOidcRateLimitClasses {
  /// The classes.
  const TomDefaultOidcRateLimitClasses({
    this.authenticationClass = 'authentication',
    this.authorizationClass = 'authorization',
  });

  /// The class of the sign-in side.
  final String authenticationClass;

  /// The class of the token-using side.
  final String authorizationClass;

  @override
  String? classOf(String operation) => switch (operation) {
    TomOidcOperations.authorize ||
    TomOidcOperations.token ||
    TomOidcOperations.logout => authenticationClass,
    TomOidcOperations.userinfo ||
    TomOidcOperations.introspect ||
    TomOidcOperations.revoke => authorizationClass,
    _ => null,
  };

  /// The operations, in their classes, to register with the rate limits'
  /// operation registry (`TomRateLimitOperations.register`).
  List<TomRateLimitOperation> operations() => [
    for (final operation in TomOidcOperations.all)
      TomRateLimitOperation(operation, rateLimitClass: classOf(operation)),
  ];
}
