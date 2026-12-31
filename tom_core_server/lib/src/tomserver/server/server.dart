import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_kernel/tom_core_kernel_io.dart';
import '../authentication/api_keys.dart';
import '../authorization/quorum.dart';
import '../authorization/quorum_configuration.dart';
import '../authentication/key_signed_requests.dart';
import '../authentication/jwt_keys.dart';
import '../authentication/jwt_signing.dart';
import '../authentication/password_peppers.dart';
import '../authentication/request_authenticators.dart';
import '../authentication/server_identity.dart';
import '../authentication/server_self_login.dart';
import '../authentication/session_cookie.dart';
import '../authentication/tenant_issuers.dart';
import '../little_things/server_exception.dart';
import '../little_things/error_response.dart';
import '../configuration/base_server_configuration.dart';
import '../configuration/feature_flags_server.dart';
import '../configuration/runtime_environment.dart';
import '../configuration/tom_config.dart';
import '../endpoints/cors.dart';
import '../endpoints/endpoint_pipeline.dart';
import '../endpoints/idempotency.dart';
import '../endpoints/openapi_document_endpoint.dart';
import '../endpoints/protocol_feature.dart';
import '../healthcheck/framework_readiness.dart';
import '../object_persistence/field_encryption.dart';
import '../privacy/privacy.dart';
import '../healthcheck/health_check.dart';
import 'development_tls.dart';
import 'graceful_shutdown.dart';
import 'mutual_tls.dart';
import 'request_ids.dart';
import 'security_headers.dart';
import 'server_clock.dart';
import '../metrics/metrics_middleware.dart';
import '../metrics/otlp_exporter.dart';
import '../tracing/otel_tracer.dart';
import '../authorization/authorization_cache.dart';
import '../ratelimit/address_guard.dart';
import '../ratelimit/rate_limit.dart';
import '../db_migration/db_migration.dart';
import '../db_migration/migration_run.dart';
import '../db_migration/schema_versions.dart';
import '../tenancy/tenancy.dart';
import '../tenancy/tenancy_startup.dart';
import '../tenancy/tenant_resolution.dart';
import '../transactions/transaction_manager.dart';
import '../transactions/transaction_recovery.dart';

/// A pass-through shelf [Middleware] that seeds the request [Request.context].
///
/// If [context] is supplied, its entries are merged into a copy of the
/// incoming request's context before the inner handler runs; otherwise the
/// request is forwarded unchanged. [id] is a label for tracing.
///
/// The entries are the same objects for every request, so a value a request
/// mutates — a [TomRequestLogInfo] — is seeded by [tomRequestLogInfoMiddleware]
/// instead.
Middleware contextSetupMiddleware(String id, [Map<String, Object>? context]) =>
    (innerHandler) {
      // FutureOr<Response> Function(Request request)
      return (request) {
        Request newRequest = request;
        if (context != null) {
          Map<String, Object> newContext = Map.from(request.context);
          newContext.addAll(context);
          newRequest = request.change(context: newContext);
        }
        return Future.sync(() => innerHandler(newRequest)).then((response) {
          return response;
        });
      };
    };

/// A [Middleware] that seeds a new [TomRequestLogInfo] under
/// [TomRequestLogInfo.contextName] into every request's context.
///
/// One instance per request, because the record is mutated per request:
/// [tomLoggingMiddleware] marks it logged, and the endpoint pipeline sets
/// whether it should be. The default pipeline installs it directly inside
/// the graceful-shutdown gate (see [TomServer.start]).
Middleware tomRequestLogInfoMiddleware() => (innerHandler) {
  return (request) => innerHandler(
    request.change(
      context: {
        ...request.context,
        TomRequestLogInfo.contextName: TomRequestLogInfo(),
      },
    ),
  );
};

/// A [Middleware] that gives every request its correlation ids before
/// anything else runs: the W3C trace context its `traceparent` header
/// continues — a new span of the caller's trace, or a new trace when the
/// request carries none or an invalid one — and the [TomRequestId] that
/// [policy] (by default [TomRequestIdPolicy.current], read per request)
/// chooses: a trusted proxy's id, else the trace id. See `request_ids.dart`
/// for the rule.
///
/// Both are published into the zone the rest of the pipeline runs in, so the
/// access-log line, an error logged during authentication and every line a
/// handler writes carry the same `request_id`, `trace_id` and `span_id` (see
/// `TomJsonLogOutput`). [tomDefaultAuthenticationMiddleware] keeps the request
/// id it finds here rather than minting a second one, so the id on a server
/// exception and in the audit trail is this one too.
///
/// The response carries the request id in the policy's header, which is what
/// a user quotes to support, and the server span as `traceparent`, so a
/// tracing client can attach the server's part of the trace to its own.
Middleware tomRequestContextMiddleware({TomRequestIdPolicy? policy}) {
  return (innerHandler) => (request) {
    final applied = policy ?? TomRequestIdPolicy.current;
    final incoming = TomTraceContext.parse(
      request.headers['traceparent'],
      traceState: request.headers['tracestate'],
    );
    final span = TomTracing.start(
      request.method,
      kind: TomSpanKind.server,
      parent: incoming,
      root: incoming == null,
      attributes: {
        'http.request.method': request.method,
        'url.path': '/${request.url.path}',
        'url.scheme': request.requestedUri.scheme,
        'network.protocol.version': request.protocolVersion,
      },
    );
    final trace =
        span?.context ?? incoming?.child() ?? TomTraceContext.newRoot();
    final requestId = applied.resolve(request, trace);
    Future<Response> serve() async {
      final response = await innerHandler(request);
      if (span != null) _concludeServerSpan(span, request, response.statusCode);
      return response.change(
        headers: {
          applied.header: requestId.value,
          'traceparent': trace.traceparent,
        },
      );
    }

    return TomRequestId.run(
      requestId,
      () => span == null
          ? TomTraceContext.run(trace, serve)
          : TomTracing.within(span, () => TomTracing.ending(span, serve)),
    );
  };
}

/// Names a request's server span after the route its endpoint matched —
/// `GET /tasks/<id>`, the OpenTelemetry HTTP convention, never the concrete
/// path — and records the status; a `5xx` marks the span failed.
void _concludeServerSpan(TomSpan span, Request request, int status) {
  final info = request.context[TomRequestLogInfo.contextName];
  final route = info is TomRequestLogInfo ? info.route : null;
  if (route != null) {
    span
      ..setName('${request.method} $route')
      ..setAttribute('http.route', route);
  }
  span.setAttribute('http.response.status_code', status);
  if (status >= 500) span.setError('HTTP $status');
}

/// Why a request carries the credentials it does — the third element of
/// [extractAuthentication]'s result.
///
/// The first two elements cannot say. A `null` principal and a `null` token is
/// the answer to four different requests: one that sent no `Authorization`
/// header, one that sent a scheme this server does not speak, one whose bearer
/// token failed verification, and one whose verified token yielded no
/// principal. Those are an anonymous caller, a misconfigured client, a rotated
/// signing key and a malformed claim set respectively, and an operator who
/// cannot tell them apart cannot act on any of them.
///
/// The distinction is for the *reader of this function*, not for the HTTP
/// client. All four still receive the same answer over the wire — see
/// `doc/server.md`, "Not Yet Implemented" — because a client able to tell "your
/// signature was wrong" from "you sent nothing" is an attacker able to tell
/// whether they guessed.
enum TomCredentialOutcome {
  /// The request had no `Authorization` header — an ordinary anonymous caller.
  noCredentials,

  /// The header named a scheme other than `Bearer`, or had no scheme at all.
  ///
  /// Nothing was read from it. A `Basic` header against a Tom server is a
  /// client configured for a different service, not an attack.
  unsupportedScheme,

  /// The header carried a bearer token that [verifyBearerToken] refused.
  ///
  /// A wrong signature, a token this deployment's key cannot check, a body
  /// that would not decode, or an empty one. This is the outcome a key
  /// rotation that missed an issuer produces, for every request from every
  /// client of that issuer.
  unreadableToken,

  /// The token verified, but no [TomPrincipal] could be built from it.
  ///
  /// The token is this deployment's own — it carries a signature this server
  /// can check — and it is handed back with the outcome: a refresh endpoint is
  /// reached with exactly it.
  ///
  /// The ordinary cause is a token that is **not live**: expired, without a
  /// readable `exp`, or with a `validUntil` that disagrees with its `exp`.
  /// [TomBearerAuthentication.convertTokenPayloadToPrincipal] refuses to build
  /// a principal from such a token (`TomTokenLifetimeException`), because
  /// signature verification deliberately does not check the lifetime.
  noPrincipal,

  /// The token verified and yielded a principal.
  authenticated,

  /// The request's path belongs to an endpoint that authenticates its callers
  /// itself ([TomEndpointCredentials]); the header was left for it, unread.
  endpointCredential,
}

/// The paths whose `Authorization` header belongs to the endpoint, not to the
/// framework.
///
/// Some callers present a credential that is not a token of this deployment:
/// an identity provider calling the SCIM endpoints presents the static bearer
/// secret it was configured with. Read by [extractAuthentication], such a
/// header would be verified as a JWT, refused, and logged as a refused
/// credential on every call. A claimed path is skipped instead: the request
/// proceeds with no principal, and the endpoint checks the header itself.
///
/// Claim a prefix only for endpoints that do check it — a claimed path is
/// unauthenticated as far as the framework knows.
abstract final class TomEndpointCredentials {
  static final Set<String> _prefixes = {};

  /// Claims every path that starts with [pathPrefix].
  static void claim(String pathPrefix) => _prefixes.add(pathPrefix);

  /// Withdraws the claim on [pathPrefix].
  static void release(String pathPrefix) => _prefixes.remove(pathPrefix);

  /// Whether [request]'s path is claimed.
  static bool claims(Request request) {
    if (_prefixes.isEmpty) return false;
    final path = request.requestedUri.path;
    return _prefixes.any(path.startsWith);
  }
}

/// [value] shortened to a length an access log can carry.
///
/// What is truncated here is client-supplied, and a client can supply
/// kilobytes of it.
String _forTheLog(String value) =>
    value.length <= 20 ? value : '${value.substring(0, 20)}…';

/// Extracts the bearer credentials from a request's `Authorization` header.
///
/// Reads the `Authorization` header and, when it carries a `Bearer <jwt>`
/// token, **verifies its signature** with [verifyBearerToken] and derives the
/// [TomPrincipal] via [TomBearerAuthentication.convertTokenPayloadToPrincipal].
/// Returns a record `(principal, token, outcome)`. The first two elements are
/// `null` whenever the request is not authenticated; [TomCredentialOutcome]
/// says which of the four ways that happened.
///
/// It never raises and never refuses: an unusable credential is treated as "no
/// credentials", because an endpoint marked `@TomPublicAccess()` has to be
/// servable through this same pipeline. Authorization decisions are made
/// downstream. Every refusal is *recorded*, though, at warning level and
/// without the credential in it — see "What reaches the log" below.
///
/// ## Why the signature is checked here
///
/// A JWT's public payload is plain base64: a client can edit any claim in it
/// and re-send it, and nothing about decoding notices. Everything this request
/// is then judged by is reconstructed from that payload — the principal, its
/// roles, and the 2FA claims whose own documentation says a client "achieves
/// nothing" by editing them. That sentence is only true if somebody checks the
/// signature, and this is the only inbound path where a client-supplied token
/// enters the server, so this is where it is checked.
///
/// The check is not conditional and there is no opt-out. A flag permitting an
/// unverified token would be the same exposure with a name, and the one
/// deployment shape that might have wanted it — a server running the
/// development keys — is already refused at boot by
/// [installJwtSigning] outside a development or test environment.
///
/// ## What reaches the log
///
/// Never the credential. A token this server cannot read may still be a live
/// credential somewhere else — the commonest reason it is unreadable is that it
/// was minted for a different deployment — and an access log is the least
/// protected place it could end up.
///
/// So a refused bearer token is described by its *reason* (from
/// [verifyBearerToken]) and a refused header by its *scheme*, and a header with
/// no scheme at all is reported as having none rather than by quoting what the
/// client sent in its place. `test/server_test.dart` holds the battery that
/// checks a presented token never appears in any line the module writes.
(TomPrincipal?, TomClientJwtToken?, TomCredentialOutcome) extractAuthentication(
  Request req,
) {
  final String? header = req.headers["authorization"];
  if (header == null) return (null, null, TomCredentialOutcome.noCredentials);
  if (TomEndpointCredentials.claims(req)) {
    return (null, null, TomCredentialOutcome.endpointCredential);
  }

  // RFC 7235 §2.1: the scheme is a token, separated from the credentials by a
  // space, and matched **case-insensitively**. Reading it case-sensitively
  // turned every request from a conformant client that spells it `bearer` into
  // an anonymous one, and said nothing anywhere.
  final space = header.indexOf(' ');
  final scheme = space < 0 ? header : header.substring(0, space);
  if (scheme.toLowerCase() != "bearer") {
    // An installed request authenticator reads this scheme: the header is
    // its, not one this server cannot read.
    if (TomRequestAuthenticators.readsScheme(scheme)) {
      return (null, null, TomCredentialOutcome.unsupportedScheme);
    }
    tomLog.warn(
      'Ignored an Authorization header this server cannot read: '
      '${space < 0 ? 'it names no scheme' : 'scheme "${_forTheLog(scheme)}"'}. '
      'The request proceeds unauthenticated.',
    );
    return (null, null, TomCredentialOutcome.unsupportedScheme);
  }

  // Verification and decoding in one call: a token that fails the signature
  // check never becomes a `TomClientJwtToken` here at all, so there is no
  // window in which an unverified one is in hand. `verifyBearerToken` has
  // already logged the reason it refused.
  final bearer = space < 0 ? "" : header.substring(space + 1).trim();
  // A bearer that is no JWT at all (three dot-separated parts) cannot be
  // this deployment's: when an installed request authenticator reads
  // bearers, it is that authenticator's, and verifying it would only log a
  // refusal on every request.
  if (bearer.split('.').length != 3 &&
      TomRequestAuthenticators.readsScheme('bearer')) {
    return (null, null, TomCredentialOutcome.unreadableToken);
  }
  final token = verifyBearerToken(bearer);
  if (token == null) return (null, null, TomCredentialOutcome.unreadableToken);

  try {
    return (
      TomBearerAuthentication.convertTokenPayloadToPrincipal(token),
      token,
      TomCredentialOutcome.authenticated,
    );
  } catch (e) {
    // A verified token that yields no principal is usually one that is no
    // longer live; otherwise its claims are malformed rather than forged, since
    // the signature is ours. The request proceeds anonymously either way.
    // Reported for
    // the same reason the signature rejection is: a credential that was
    // refused and said nothing is the one an operator cannot investigate. The
    // token itself is kept: it is still this deployment's, and a refresh
    // endpoint is reached with exactly it.
    tomLog.warn('Bearer token verified but yielded no principal: $e');
    return (null, token, TomCredentialOutcome.noPrincipal);
  }
}

/// Resolves the effective [TomPrincipal] for a request from its credentials.
///
/// Two answers are available: what [TomAuthorizationCache] holds for
/// [clientToken], and [tokenPrincipal] — the one [extractAuthentication]
/// derived from the token itself. A cache hit wins; a cache miss, and a request
/// with no token at all, fall back to the token principal.
///
/// An expired cache entry is neither, and resolves to `null` — the same answer
/// a request bearing no credentials gets. That is deliberate and is the reason
/// this lives in its own function:
///
/// - It must not throw. The expiry is raised as a distinct exception type
///   precisely because it is a prompt to re-authorize rather than a failure, so
///   letting it escape would hand the client whatever the generic error handler
///   makes of an unrecognised exception (an HTTP 500, by default) instead of an
///   answer it can act on.
/// - It must not fall back to [tokenPrincipal]. The cache entry's lifetime *is*
///   the token's — `TomAuthorizationCache` reads it from the token's `exp`
///   claim — so an expired entry means *this token* has expired, and
///   [extractAuthentication] has already declined to build a principal from
///   it: [TomBearerAuthentication.convertTokenPayloadToPrincipal] enforces the
///   token's lifetime whether or not anything was cached. Serving an expired
///   entry's principal would be the one path around that check.
///
/// Resolving to no principal keeps the cache from changing the answer in the
/// dangerous direction: a protected endpoint refuses the request through the
/// ordinary access-denied path, while an unauthenticated one — a refresh or
/// re-login endpoint, say — is still reachable, and still receives the token
/// itself from the request zone.
Future<TomPrincipal?> _resolveRequestPrincipal(
  TomClientJwtToken? clientToken,
  TomPrincipal? tokenPrincipal,
) async {
  if (clientToken == null) return tokenPrincipal;
  try {
    return await TomAuthorizationCache.getPrincipal(clientToken) ??
        tokenPrincipal;
  } on TomAuthorizationCacheException catch (e) {
    // Logged at info, not warning: an aged-out or revoked session is the cache
    // working, not a fault. It is worth a line because the request that follows
    // will be refused for a reason the endpoint cannot name — from there it
    // looks like an unauthenticated caller, which is exactly what it now is.
    tomLog.info(
      "The presented token no longer yields a principal (${e.key}); "
      "the request proceeds unauthenticated",
    );
    return null;
  }
}

/// The token of a `Bearer` [header], or `null`.
String? _bearerOf(String? header) {
  if (header == null) return null;
  final space = header.indexOf(' ');
  if (space < 0 || header.substring(0, space).toLowerCase() != 'bearer') {
    return null;
  }
  final token = header.substring(space + 1).trim();
  return token.isEmpty ? null : token;
}

/// The default authentication [Middleware] of a [TomServer].
///
/// For each request it:
/// 1. extracts bearer credentials with [extractAuthentication];
/// 2. resolves the effective [TomPrincipal] — preferring a principal cached for
///    the client token by [TomAuthorizationCache], falling back to the one
///    derived directly from the token, and resolving to *no* principal when the
///    cache reports the entry expired or the token revoked (see
///    [_resolveRequestPrincipal]);
/// 3. runs the inner handler inside a [runZoned] scope whose [TomZoneValues]
///    expose the shelf [Request], the ambient [TomExecutionContext], the
///    resolved [TomPrincipal], the [TomClientJwtToken], and a fresh
///    [TomRequestId] — making them recoverable anywhere in the request via
///    `getFromCurrentZone` — and inside a
///    [TomTransactionManager.runInTransactionScope], giving the request its own
///    current transaction.
///
/// [id] labels the middleware for tracing; the optional [context] is merged
/// into the request context before handling. Replace it via
/// `TomBaseServerConfiguration.authenticationMiddleware` to customise
/// authentication.
Middleware tomDefaultAuthenticationMiddleware(
  String id, [
  Map<String, Object>? context,
]) => (innerHandler) {
  // FutureOr<Response> Function(Request request)
  return (request) {
    Request newRequest = request;
    if (context != null) {
      Map<String, Object> newContext = Map.from(request.context);
      newContext.addAll(context);
      newRequest = request.change(context: newContext);
    }
    return Future<Response>.sync(() async {
      // A browser session keeps its token in a cookie (TomSessionCookie): with
      // no Authorization header, the cookie's token is read as the bearer, and
      // the request is held to the CSRF check below.
      final session = TomSessionCookie.current;
      final cookieToken = request.headers['authorization'] == null
          ? session?.tokenOf(request)
          : null;
      final fromCookie = cookieToken != null && cookieToken.isNotEmpty;
      // A tenant's token is verified against its tenant's keys, read here
      // (async) so the verification below can stay synchronous.
      final issuers = TomTenantIssuers.current;
      if (issuers != null) {
        final presented = fromCookie
            ? cookieToken
            : _bearerOf(request.headers['authorization']);
        if (presented != null) await issuers.prepare(presented);
      }
      var (
        TomPrincipal? callPrincipal,
        TomClientJwtToken? clientToken,
        TomCredentialOutcome outcome,
      ) = extractAuthentication(
        fromCookie
            ? request.change(headers: {'authorization': 'Bearer $cookieToken'})
            : request,
      );
      if (fromCookie && callPrincipal != null) {
        try {
          session!.checkCsrf(request);
        } on TomSessionCookieException catch (refused) {
          tomLog.warn(
            'Refused a cookie-authenticated ${request.method} to '
            '${request.requestedUri.path}: CSRF check failed '
            '(${refused.parameters?['reason']}).',
          );
          return tomErrorResponse(refused, status: 403, request: request);
        }
      }
      // The outcome leads, because it is the part the other two cannot express:
      // an anonymous request and one whose token this deployment could not read
      // both interpolate as "null and null".
      tomLog.trace(
        "${outcome.name}: extracted $callPrincipal and $clientToken from incoming request to ${request.requestedUri}",
      );
      var principal = await _resolveRequestPrincipal(
        clientToken,
        callPrincipal,
      );
      // An API key is read only when no Authorization header was: a request
      // presenting both is answered as the bearer it presented, so a key never
      // widens what a signed-in user may do.
      TomApiKeyIdentity? apiKey;
      if (outcome == TomCredentialOutcome.noCredentials) {
        final presented = request.headers[TomApiKeys.header];
        if (presented != null) {
          final keys = TomApiKeys.current;
          final accepted = keys == null
              ? null
              : await keys.authenticate(presented);
          if (accepted == null) {
            // [TomApiKeys.authenticate] has logged why it refused the key;
            // a server with no keys installed says so here.
            if (keys == null) {
              tomLog.warn(
                'Ignored an X-API-Key header: this server has no API keys '
                'installed. The request proceeds unauthenticated.',
              );
            }
          } else {
            (principal, apiKey) = accepted;
          }
        }
      }
      // A request signed with a device key (TomKeySignedRequests), read only
      // when installed and nothing else authenticated the request. Its body
      // is read for the signature and handed on as read.
      String? signedTenant;
      // The body, read at most once — by the signed-request check or an
      // authenticator — and handed on to the handler as read.
      final body = TomRequestBody(request);
      final signedRequests = TomKeySignedRequests.current;
      if (signedRequests != null &&
          outcome == TomCredentialOutcome.noCredentials &&
          !fromCookie &&
          apiKey == null &&
          request.headers.containsKey(TomKeySignedRequests.header)) {
        final key = await signedRequests.authenticate(
          request,
          await body.bytes(),
        );
        if (key != null) {
          principal = key.tenantedPrincipal;
          signedTenant = principal.tenant;
        }
      }
      // Mutual TLS: a listed client certificate names a service principal. It
      // is the request's principal when nothing else authenticated it, and
      // the only one accepted on a path reserved for services.
      final mutualTls = TomMutualTls.current;
      if (mutualTls != null) {
        final service = mutualTls.principalFor(request);
        if (mutualTls.requires(request)) {
          if (service == null) {
            return tomErrorResponse(
              TomMutualTls.certificateRequired(request),
              status: 401,
              request: request,
            );
          }
          (principal, clientToken, apiKey) = (service, null, null);
        } else if (service != null &&
            outcome == TomCredentialOutcome.noCredentials &&
            !fromCookie &&
            apiKey == null) {
          principal = service;
        }
      }
      // The application's own credentials (TomRequestAuthenticators), asked
      // in order when nothing above authenticated the request and its
      // Authorization header is not this deployment's token: the first that
      // answers decides. A refusal is answered here, with the
      // authenticator's status and body, before any handler runs.
      final authenticators = TomRequestAuthenticators.current;
      if (authenticators.isNotEmpty &&
          principal == null &&
          !(mutualTls?.requires(request) ?? false) &&
          (outcome == TomCredentialOutcome.noCredentials ||
              outcome == TomCredentialOutcome.unsupportedScheme ||
              outcome == TomCredentialOutcome.unreadableToken)) {
        for (final authenticator in authenticators) {
          final answer = await authenticator.authenticate(request, body);
          switch (answer) {
            case null:
              continue;
            case TomRequestAuthenticationRefused():
              tomLog.info(
                'Refused a ${request.method} to ${request.requestedUri.path}: '
                '${authenticator.runtimeType} answered ${answer.status} '
                '(${answer.errorKey}).',
              );
              return answer.response();
            case TomRequestAuthenticated(principal: final authenticated):
              principal = authenticated;
              signedTenant = authenticated.tenant;
          }
          break;
        }
      }
      request = body.handOn(request);
      newRequest = body.handOn(newRequest);
      // The tenant, when the deployment has tenancy: the verified token's
      // claim, or what the host or a header names — see
      // TomTenancy.resolveRequest. A refusal is answered here, before any
      // handler runs, so nothing downstream sees a request in a tenant it may
      // not enter.
      final tenancy = TomTenancy.current;
      String? tenant;
      if (tenancy != null) {
        final claim = clientToken?.payload?['tenant'] ?? signedTenant;
        final resolution = tenancy.resolveRequest(
          request,
          claim: claim is String ? claim : null,
        );
        if (resolution.isRejected) return _tenantRejection(resolution);
        tenant = resolution.tenant;
      }
      TomZoneValues zoneValues = TomZoneValues({
        Request: request,
        TomExecutionContext: tomExecutionContext,
        TomPrincipal: principal,
        TomClientJwtToken: clientToken,
        TomApiKeyIdentity: apiKey,
        TomRequestId: getFromCurrentZone<TomRequestId>() ?? TomRequestId(),
      });
      zoneValues[TomZoneValues] = zoneValues;
      // Each request also gets its own current transaction, for the same reason
      // it gets its own principal: two requests interleaving in one isolate must
      // not be able to see — let alone commit or roll back — each other's work.
      // The texts the request renders show dates in the signed-in user's
      // zone (TomResourceContext.timeZone), UTC without one.
      final readerZone = TomResourceContext.knownTimeZone(principal?.timezone);
      Future<Response> handle() async =>
          await TomTransactionManager.runInTransactionScope(
            () => runZoned<FutureOr<Response>>(
              zoneValues: zoneValues.zoneValues,
              () => readerZone == null
                  ? innerHandler(newRequest)
                  : TomResourceContext.run({
                      TomResourceContext.timeZoneName: readerZone,
                    }, () => innerHandler(newRequest)),
            ),
          );
      return tenancy == null ? handle() : TomTenantContext.run(tenant, handle);
    }).then((response) {
      return response;
    });
  };
};

/// The response refusing a request whose tenant [resolution] rejected: its
/// status, and the key and message as a JSON error.
Response _tenantRejection(TomTenantResolution resolution) => Response(
  resolution.status!,
  body: jsonEncode({'error': resolution.key, 'message': resolution.message}),
  headers: {TomHeader.contentType: TomMimeType.json.toHeaderValue()},
);

/// The default request-logging [Middleware] of a [TomServer].
///
/// After the inner handler produces a response, it emits a single
/// `[<appId>] HTTP/<version> [<method>] <url> ... <status>` info line — but only
/// when the request's [TomRequestLogInfo] (read from the request context) has
/// `shouldBeLogged == true` and has not already been logged, after which it
/// marks `hasBeenLogged`. This one-shot guard prevents duplicate lines when the
/// pipeline retries or re-enters. It is the default value of
/// `TomBaseServerConfiguration.loggingMiddleware`.
///
/// The line opens with [tomAppId] so a deployment that runs several servers can
/// tell their access logs apart once collected in one place — the requested URI
/// carries a port, but that only separates them while they are separate ports
/// on one host. The prefix is omitted entirely when no application id is
/// configured, so a single-server deployment sees the line unchanged.
///
/// **It logs a response, not an outcome.** [TomServer.start] places it above
/// both error layers precisely so that a request rejected during authentication
/// has been turned into a response before it arrives here — which is what makes
/// a rejection appear in the access log at all. The one case still absent is an
/// error that escapes *both* layers, because no response was produced and there
/// is no status to write; `_handleError` logs that error itself, and shelf
/// answers the client.
Middleware tomLoggingMiddleware() => (innerHandler) {
  // FutureOr<Response> Function(Request request)
  return (request) {
    TomRequestLogInfo? logInfo =
        request.context[TomRequestLogInfo.contextName] as TomRequestLogInfo;
    return Future.sync(() => innerHandler(request)).then((response) {
      if ((logInfo.shouldBeLogged == true && logInfo.hasBeenLogged == false)) {
        final appId = tomAppId;
        tomLog.info(
          "${appId.isEmpty ? "" : "[$appId] "}HTTP/${request.protocolVersion} [${request.method}] /${request.url} ${request.requestedUri} ${response.statusCode} ${response.encoding}",
        );
        logInfo.hasBeenLogged = true;
      }
      return response;
    });
  };
};

/// A [Handler] that ignores the request and always replies with [statusCode].
///
/// Useful as a terminal handler or a placeholder in a [Cascade]; [id] labels it
/// for tracing.
Handler noopHandler(String id, int statusCode) {
  return (Request r) {
    tomLog.trace("noopHandler $id");
    return Response(statusCode);
  };
}

/// Wraps the inner handler so thrown errors are routed to [errorHandler].
///
/// When the inner handler throws, the error and stack trace are logged and
/// passed to [errorHandler]; a non-null result becomes the response, otherwise
/// the error is rethrown to the next outer handler. A [HijackException] (an
/// accepted WebSocket upgrade) passes through untouched, to shelf's adapter. [id] labels the layer for
/// tracing. The pipeline installs two layers — an outer one (using the
/// authentication error handler) and an inner one (using the main error
/// handler) — see [TomServer.start].
Middleware _handleError(
  Response? Function(Request, Object, StackTrace) errorHandler,
  String id,
) => (innerHandler) {
  // FutureOr<Response> Function(Request request)
  return (request) {
    tomLog.trace("handleError $id before passing through");
    return Future.sync(() => innerHandler(request)).then(
      (response) {
        // no error
        tomLog.trace("passed through handleError $id without error...");
        return response;
      },
      onError: (Object error, StackTrace stacktrace) {
        // An accepted WebSocket upgrade (or any other hijack) is control
        // flow for shelf's adapter, not an error: answering it would make
        // shelf write a reply over the socket the handler took over.
        if (error is HijackException) {
          Error.throwWithStackTrace(error, stacktrace);
        }
        tomLog.error("handleError $id caught error... $error");
        tomPrintStackTrace(stacktrace);
        Response? errorResult = errorHandler(request, error, stacktrace);
        if (errorResult != null) {
          return errorResult;
        }
        throw error;
      },
    );
  };
};

/// Per-request logging state carried in the shelf request context.
///
/// [tomRequestLogInfoMiddleware] seeds a new instance under [contextName] into
/// every request at the start of the pipeline; [tomLoggingMiddleware] reads it to decide whether to emit
/// the access-log line and to mark it as logged. Set [shouldBeLogged] to
/// `false` (e.g. for health checks) to suppress the line.
class TomRequestLogInfo {
  /// The request-context key under which the [TomRequestLogInfo] is stored.
  static const String contextName = "loggingInfo";

  /// Whether the access-log line for this request has already been emitted.
  bool hasBeenLogged = false;

  /// Whether this request should produce an access-log line at all.
  bool shouldBeLogged = true;

  /// The pattern of the endpoint that served the request (`/tasks/<id>`), set
  /// by the endpoint pipeline; `null` while no endpoint has matched. The
  /// request metrics label requests with it.
  String? route;

  @override
  String toString() =>
      "TomRequestLogInfo should=$shouldBeLogged has=$hasBeenLogged "
      "route=$route";
}

/// The HTTP entry point of a Tom server application.
///
/// Built from a [TomBaseServerConfiguration], a [TomServer] assembles a shelf
/// [Pipeline] — context setup, error handling, authentication, logging — in
/// front of the endpoint [Router] and binds it to a socket in [start]. TLS,
/// host/port, isolate sharing, compression, and the powered-by / server headers
/// all come from the configuration. The error and authentication-error handlers
/// translate thrown exceptions into JSON error responses and default to
/// [errorHandler] unless overridden on the configuration.
/// Thrown by [TomServer.start] when, outside a development or test runtime,
/// it would serve TLS without its own key: `certificateChain` / `privateKey`
/// unset, or holding the development pair generated for this machine.
///
/// Key `server.tls.development_pair`; `parameters` carries `fields`, the
/// comma-separated fields at fault (`certificateChain`, `privateKey`). The
/// development pair (`TomDevelopmentTls`) is a fallback nobody chose: refused
/// as tom_crypto refuses its development keys, under the same rule
/// (`TomDevMode.permitsDevelopmentFallbacks`).
///
/// [clientThrow] is `false`: raised during the start, before anything is
/// migrated or bound, so the failure is a server that did not start.
class TomDevelopmentTlsException extends TomServerException {
  /// Creates the refusal for the [fields] at fault.
  TomDevelopmentTlsException(List<String> fields)
    : super(
        'server.tls.development_pair',
        'TLS is enabled and ${fields.join(' and ')} '
            '${fields.length == 1 ? 'is' : 'are'} not configured (or hold the '
            'development pair generated for this machine). Set certificateChain '
            'and privateKey (CERTIFICATE_CHAIN, PRIVATE_KEY), set noSsl when a '
            'proxy terminates TLS, or run under a development or test '
            'environment.',
        parameters: {'fields': fields.join(', ')},
        clientThrow: false,
      );
}

class TomServer {
  /// The configuration that drives binding, TLS, and pipeline composition.
  TomBaseServerConfiguration configuration;

  /// The TLS context this server is serving with, or `null` when it is serving
  /// plaintext.
  ///
  /// Built by [start] from the configuration's certificate chain and private
  /// key, and left `null` when `noSsl` is set — so, like [router], this is a
  /// handle that only means anything *after* the server has been started, and
  /// reads `null` on one that has not been. A caller asking beforehand whether
  /// TLS was *requested* wants `configuration.noSsl`; this answers what the
  /// bound socket actually ended up with.
  SecurityContext? securityContext;

  /// The endpoint router, initialised during [start].
  Router? router;

  /// Maps a thrown error to a JSON error response (HTTP 500).
  ///
  /// The body is [tomErrorEnvelope] — the package's single definition of the
  /// wire error shape, which this handler renders and does not define — or,
  /// for a request whose `Accept` names `application/problem+json`, the same
  /// fields as an RFC 9457 problem document ([tomErrorResponse]). Every
  /// response carries the `x-tom-error: true` header and declares its media
  /// type. Overridden by
  /// `TomBaseServerConfiguration.errorHandler` when provided.
  ///
  /// It carries **no message**, which is also what makes it safe: the envelope
  /// reports `errorKey` for a client to resolve against its own resources and
  /// never `defaultUserMessage`, so no exception's text can escape through it.
  /// A replacement that adds a message takes on the obligation the envelope
  /// avoids, and must read it through [TomServerException.clientMessage] rather
  /// than from the field — `clientThrow` binds the value, not the handler.
  Response? Function(Request, Object, StackTrace) errorHandler =
      (request, error, stacktrace) =>
          // The media type is part of the contract, not decoration: the body
          // is an envelope (or, when the caller asked for one, a problem
          // document) a client is expected to decode and branch on, so it is
          // declared as one — see tomErrorResponse.
          tomErrorResponse(error, status: 500, request: request);

  /// Error handler applied by the outer pipeline layer (authentication phase).
  ///
  /// Defaults to the configuration's `authenticationErrorHandler`, falling back
  /// to [errorHandler].
  Response? Function(Request, Object, StackTrace)? authenticationErrorHandler;

  /// The middleware that emits the per-request access log; from the
  /// configuration (defaults to [tomLoggingMiddleware]).
  late Middleware loggingMiddleware;

  /// Creates a server from [configuration], wiring the error, authentication-
  /// error, and logging handlers from it (falling back to the defaults).
  TomServer(this.configuration) {
    errorHandler = configuration.errorHandler ?? errorHandler;
    authenticationErrorHandler =
        configuration.authenticationErrorHandler ?? errorHandler;
    loggingMiddleware = configuration.loggingMiddleware;
  }

  /// Logs the deployment in, initialises the router, composes the pipeline, and
  /// binds the socket.
  ///
  /// The login comes first: when the configuration carries a service
  /// credential, [TomServerSelfLogin.loginAndInstall] installs the deployment's
  /// own principal before anything is bound, so no request is ever served with
  /// user grants uncapped. A configured deployment that cannot log in has the
  /// error logged and rethrown and **no socket is bound**; one that configured
  /// no credential skips the login and is unaffected.
  ///
  /// The rest builds the TLS [SecurityContext] (unless `noSsl`), resolves the
  /// listen address (`host`, or any-IPv4 when empty or `listenToAnyIp`),
  /// optionally wraps the router in a [Cascade] with the configuration's
  /// pre/post handlers, then serves the assembled pipeline on the configured
  /// port (with `shared` sockets when running multiple isolates).
  ///
  /// Returns the bound [HttpServer], so the future completes **when the socket
  /// is listening** and not before. Three things follow, and each was missing
  /// while this returned `void`:
  ///
  ///  * a bind failure — a port already in use, an unreadable certificate, a
  ///    malformed private key — rejects the returned future instead of
  ///    surfacing as an unhandled asynchronous error from a future nobody
  ///    holds;
  ///  * a caller can tell *listening* from *called*, which is what a test or a
  ///    supervisor needs before it sends the first request;
  ///  * the socket can be closed, so a server can be shut down by whoever
  ///    started it rather than only by ending the process.
  ///
  /// Awaiting is optional and nothing about the old shape is lost: a caller
  /// that ignores the future gets exactly the fire-and-forget behaviour it had,
  /// because the bound socket keeps the isolate alive on its own. What changes
  /// is that ignoring it is now a choice rather than the only option.
  Future<HttpServer> start() async {
    // Before anything is configured, migrated or bound: a server that would
    // serve TLS without its own key outside development does not start at
    // all.
    checkDevelopmentTlsMaterial();
    logDevelopmentFallbacks();
    // Then, so every outgoing call the start makes — the deployment's own
    // login included — runs under the configured policies.
    configureHttpClients();
    // Next, so the start's own outgoing calls and SQL are traced too.
    configureTracing();
    configureSecurity();
    configureFeatureFlags();
    configureRequestIds();
    configureIdempotency();
    await configureFieldEncryption();
    configurePrivacy();
    await configureServerIdentity();
    await configureTenancy();
    await migrateOnStart();
    await guardSchemaOnStart();
    await recoverTransactions();
    await _installServerPrincipal();
    warnOnUnenforcedResourceKeys();

    if (!configuration.noSsl) {
      securityContext = SecurityContext()
        ..useCertificateChainBytes(utf8.encode(configuration.certificateChain))
        ..usePrivateKeyBytes(utf8.encode(configuration.privateKey));
    }

    var ip = (configuration.host).isEmpty
        ? InternetAddress.anyIPv4
        : configuration.host;

    if (configuration.listenToAnyIp == true) {
      ip = InternetAddress.anyIPv4;
    }

    String? poweredByHeader = ((configuration.poweredByHeader).isEmpty)
        ? null
        : configuration.poweredByHeader;

    // Serving the OpenAPI document is opt-in per deployment: an empty setting
    // leaves `GET /openapi.json` answering 404.
    TomOpenApiServer.globalSettingDocumentPath =
        configuration.openApiDocument.isEmpty
        ? null
        : configuration.openApiDocument;

    // The framework's clock: a clock file honoured only where the
    // configuration enables test support (TomServerClock), unless the
    // application installed a clock of its own.
    if (identical(TomClock.current, TomClock.system)) {
      TomServerClock.install(configuration);
    }

    // Password pepper keys, when the configuration names them and the
    // application did not install its own (TomPasswordPeppers).
    if (TomPasswordPeppers.currentVersion == null) {
      TomPasswordPepperConfiguration.installFromConfiguration();
    }
    _logCryptoImplementation();

    // Rate limits, address filters and blocks, when the configuration names
    // any and the application did not install its own.
    if (TomRateLimits.current == null) {
      final limits = TomRateLimits.fromConfiguration();
      if (limits != null) TomRateLimits.install(limits);
    }

    // The M-of-N quorum, when the configuration names one and the application
    // did not install its own.
    if (TomQuorum.current == null) {
      final quorum = TomQuorumConfiguration.fromConfiguration();
      if (quorum != null) TomQuorum.install(quorum);
    }

    _startMetricsExport();
    _configureLogging();
    if (configuration.frameworkReadiness &&
        TomHealthServer.readinessAnalyzer is TomDefaultHealthAnalyzer) {
      TomHealthServer.installReadinessAnalyzer(
        TomFrameworkReadinessAnalyzer(
          readyWithDevelopmentFallbacks:
              configuration.readyWithDevelopmentFallbacks,
        ),
      );
    }

    // let the router be set up...
    router = TomEndpointRouting().initializeRouter();

    // setup cascade if pre- or postExecutionHandler are present
    Handler routerHandler = router!.call;

    // A proposal its quorum approved runs through the router, as its
    // requester; the endpoint pipeline expects the request's log record.
    final quorumRouter = router!;
    TomQuorum.globalSettingExecutor = (request) async => quorumRouter.call(
      request.change(
        context: {
          ...request.context,
          TomRequestLogInfo.contextName: TomRequestLogInfo(),
        },
      ),
    );

    if (configuration.preExecutionHandler != null ||
        configuration.postExecutionHandler != null) {
      Cascade handlerCascade = Cascade();
      if (configuration.preExecutionHandler != null) {
        handlerCascade = handlerCascade.add(configuration.preExecutionHandler!);
      }
      handlerCascade = handlerCascade.add(routerHandler);
      if (configuration.postExecutionHandler != null) {
        handlerCascade = handlerCascade.add(
          configuration.postExecutionHandler!,
        );
      }
      routerHandler = handlerCascade.handler;
    }

    // Configure a pipeline that handles errors and logs requests.
    //
    // The logging middleware sits **above both error layers**, and that
    // placement is the whole of what makes the access log complete. Shelf
    // applies middleware in the order it is added, so "earlier" is "closer to
    // the client": logging here wraps the error layers, which means a request
    // that fails while its principal is being established — an expired token, a
    // token signed by the wrong key, an authorization cache that cannot be
    // reached — has already been turned into a response by the time logging
    // sees it, and is logged like any other.
    //
    // Below them it could not be. The error layer converts a throw into a
    // response, so anything further in never runs for a rejected request; the
    // operator read a quiet server for exactly the requests worth reading
    // about, while `_handleError`'s own error line named neither method, path,
    // status nor protocol version and so could be correlated with nothing.
    //
    // The metrics pair sits at the very edge. A scrape is answered before
    // anything else sees it — see `metrics_middleware.dart` for why — and every
    // other request is measured around everything, so its status is the one
    // the client received.
    //
    // The address guard is outside everything: a request from a denied or
    // blocked address is refused before it is drained, measured, logged or
    // authenticated, and costs the server as little as it can.
    final handler = Pipeline()
        .addMiddleware(tomAddressGuardMiddleware())
        .addMiddleware(gracefulShutdown.middleware())
        .addMiddleware(tomRequestLogInfoMiddleware())
        .addMiddleware(
          configuration.metricsEndpoint
              ? tomMetricsEndpointMiddleware(
                  path: configuration.metricsPath,
                  token: configuration.metricsToken,
                )
              : (inner) => inner,
        )
        .addMiddleware(tomRequestContextMiddleware())
        // Outside both error layers, so an error response carries the
        // security headers too.
        .addMiddleware(tomSecurityHeadersMiddleware())
        .addMiddleware(tomRequestMetricsMiddleware())
        .addMiddleware(loggingMiddleware)
        .addMiddleware(
          _handleError(
            authenticationErrorHandler ?? errorHandler,
            "OuterErrorHandler",
          ),
        )
        .addMiddleware(
          configuration.authenticationMiddleware ??
              tomDefaultAuthenticationMiddleware(
                "tomDefaultAuthenticationMiddleware",
              ),
        )
        // Inside authentication, where the principal and the API key it is
        // counted by are in the zone; a no-op while no limits are installed.
        .addMiddleware(tomRateLimitMiddleware())
        .addMiddleware(_handleError(errorHandler, "InnerErrorHandler"))
        .addHandler(routerHandler);

    // For running in containers, we respect the PORT environment variable.
    final port = configuration.port;
    HttpServer server = switch (configuration.noSsl) {
      true => await serve(
        handler,
        ip,
        port,
        poweredByHeader: poweredByHeader,
        shared: configuration.isolateCount > 1,
      ),
      false => switch (TomMutualTls.current) {
        // Mutual TLS: the socket asks every client for a certificate, and
        // each request carries the one it presented.
        final TomMutualTls mutualTls => await mutualTls.serve(
          handler,
          ip,
          port,
          securityContext: securityContext!,
          poweredByHeader: poweredByHeader,
          shared: configuration.isolateCount > 1,
        ),
        null => await serve(
          handler,
          ip,
          port,
          securityContext: securityContext,
          poweredByHeader: poweredByHeader,
          shared: configuration.isolateCount > 1,
        ),
      },
    };
    if (configuration.noSsl && TomMutualTls.current != null) {
      tomLog.warn(
        'Mutual TLS is configured but the server serves plain HTTP '
        '(noSsl): no client certificate can be presented, so every path '
        'mutual TLS requires answers 401.',
      );
    }

    if (configuration.autoCompress) {
      server.autoCompress = true;
    }

    String? serverHeader = ((configuration.serverHeader).isEmpty)
        ? null
        : configuration.serverHeader;
    if (serverHeader != null) {
      server.serverHeader = serverHeader;
    }

    tomLog.info(
      'Server listening on port ${server.port} ${server.address} ${securityContext != null ? "SSL" : "no SSL"} at ${tomNow().toLocal()}',
    );
    _hookShutdown(server);
    // The protocol features' own transports, once the socket is bound: a
    // transport reaches the operations through this pipeline, so its calls
    // pass the same guard, authentication, limits and checks.
    await TomProtocolFeatures.startAll(TomProtocolTransportContext(handler));
    return server;
  }

  /// The graceful shutdown of this server; [start] hands it the bound socket
  /// and runs it on SIGTERM and SIGINT. See `graceful_shutdown.dart`.
  late final TomGracefulShutdown gracefulShutdown = TomGracefulShutdown(
    gracePeriod: Duration(seconds: configuration.shutdownGracePeriodSeconds),
    readinessDelay: Duration(
      seconds: configuration.shutdownReadinessDelaySeconds,
    ),
  );

  /// Shuts this server down gracefully: readiness off, no new requests, the
  /// requests and scheduled work in flight finished within the grace period,
  /// leases released and pools closed — the protocol features' own
  /// transports stopped first ([TomProtocolFeatures.stopAll]). Idempotent. A
  /// signal runs it through `tomShutdownCleanup`; calling it directly never
  /// ends the process.
  Future<void> shutdown() async {
    await TomProtocolFeatures.stopAll();
    await gracefulShutdown.shutdown();
  }

  /// Hands [server] to [gracefulShutdown] and registers it with
  /// `tomShutdownCleanup` for SIGTERM (where the platform can watch it) and
  /// SIGINT.
  ///
  /// The cleanup's phase timeout is raised to cover the readiness delay and
  /// the grace period, since the whole shutdown runs inside its signal-handler
  /// phase and would otherwise be abandoned after the default ten seconds.
  void _hookShutdown(HttpServer server) {
    gracefulShutdown.httpServer = server;
    if (!Platform.isWindows) {
      tomShutdownCleanup.addSignal(ProcessSignal.sigterm);
    }
    tomShutdownCleanup.addSignalHandler((_) => shutdown());
    final needed =
        gracefulShutdown.readinessDelay +
        gracefulShutdown.gracePeriod +
        const Duration(seconds: 5);
    if (tomShutdownCleanup.phaseTimeout < needed) {
      tomShutdownCleanup.phaseTimeout = needed;
    }
    if (configuration.exitOnShutdownSignal) {
      tomShutdownCleanup.exitAfterSignalShutdown = true;
    }
  }

  /// The tracer [configureTracing] installed, or `null` when tracing is off.
  TomOtelTracer? tracer;

  /// Installs the tracer the configuration asks for
  /// ([TomOtelTracer.fromConfiguration]) — spans exported to
  /// [TomBaseServerConfiguration.otlpEndpoint], under the application id as
  /// `service.name` — and registers it for a final export at shutdown. Does
  /// nothing when [TomBaseServerConfiguration.tracing] is off, or when a
  /// tracer is already installed: an application installing its own with
  /// [TomTracing.install] keeps it.
  ///
  /// Called by [start]. Throws `tracing.config.no_endpoint` when tracing is on
  /// with no endpoint to export to.
  void configureTracing() {
    if (TomTracing.tracer != null) return;
    final appId = tomAppId;
    final configured = TomOtelTracer.fromConfiguration(
      configuration,
      serviceName: appId.isEmpty ? 'tom_server' : appId,
    );
    if (configured == null) return;
    TomTracing.install(configured);
    tomShutdownCleanup.addClosable(configured);
    tracer = configured;
  }

  /// The configuration key holding the resilience settings of outgoing HTTP
  /// calls — see [configureHttpClients].
  static const String httpClientConfigurationKey = 'httpClient';

  /// Applies the [httpClientConfigurationKey] map of [config] (the server
  /// configuration unless given): to [TomHttpResilience] the timeout,
  /// deadline, retry, circuit-breaker and bulkhead defaults of every outgoing
  /// framework call and the policies of named destinations
  /// ([TomHttpResilience.configure]); to [TomOutboundConnections] its
  /// `proxy` (a forward proxy, credentials as secret references) and
  /// `addressGuard` ([TomOutboundConnections.configure]), which every
  /// framework client made without its own inner client connects through.
  ///
  /// Called by [start]. Without the key the framework defaults stand — a
  /// 30-second timeout among them, no proxy and no guard (the webhook
  /// transport guards its own deliveries). Throws
  /// `http.client.config.invalid` for a value of the wrong shape, so a
  /// misspelt setting stops the start rather than leaving a dependency
  /// unprotected.
  static void configureHttpClients([TomServerConfigResourceProvider? config]) {
    final provider =
        config ?? TomServerConfigResourceProvider.getServerConfig();
    if (!provider.exists(httpClientConfigurationKey)) return;
    final settings = provider.get(httpClientConfigurationKey);
    TomHttpResilience.configure(settings);
    TomOutboundConnections.configure(settings);
  }

  /// Applies the [TomRequestIdPolicy.configurationKey] map of [config] (the
  /// server configuration unless given) with [TomRequestIdPolicy.configure]:
  /// the request-id header and the proxies it is believed from. Called by
  /// [start]. Without the key `X-Request-Id` is echoed and believed from no
  /// one, so every request runs under its trace id.
  static void configureRequestIds([TomServerConfigResourceProvider? config]) {
    final provider =
        config ?? TomServerConfigResourceProvider.getServerConfig();
    if (!provider.exists(TomRequestIdPolicy.configurationKey)) return;
    TomRequestIdPolicy.configure(
      provider.get(TomRequestIdPolicy.configurationKey),
    );
  }

  /// Applies the browser- and transport-security settings of [config] (the
  /// server configuration unless given), each when its key is present:
  /// [TomSecurityHeaders.configurationKey] (`securityHeaders`),
  /// [TomCors.configurationKey] (`cors`),
  /// [TomSessionCookie.configurationKey] (`sessionCookie`) and
  /// [TomMutualTls.configurationKey] (`mutualTls`). Called by [start].
  ///
  /// Without them the security headers are sent with their defaults, no
  /// cross-origin page may read a response, no request is authenticated by a
  /// cookie, and no client certificate is asked for. A malformed value stops
  /// the start, with the key of the setting it belongs to.
  static void configureSecurity([TomServerConfigResourceProvider? config]) {
    final provider =
        config ?? TomServerConfigResourceProvider.getServerConfig();
    for (final (key, configure) in <(String, void Function(Object?))>[
      (TomSecurityHeaders.configurationKey, TomSecurityHeaders.configure),
      (TomCors.configurationKey, TomCors.configure),
      (TomSessionCookie.configurationKey, TomSessionCookie.configure),
      (TomMutualTls.configurationKey, TomMutualTls.configure),
    ]) {
      if (provider.exists(key)) configure(provider.get(key));
    }
  }

  /// Installs the flags of the [TomFeatureFlagsServer.configurationKey] map
  /// of [config] (the server configuration unless given) as the feature-flag
  /// provider — see [TomFeatureFlagsServer.configure]. Called by [start].
  /// Without the key the installed provider stands: every flag reads its
  /// default unless the application installed one.
  static void configureFeatureFlags([TomServerConfigResourceProvider? config]) {
    final provider =
        config ?? TomServerConfigResourceProvider.getServerConfig();
    if (!provider.exists(TomFeatureFlagsServer.configurationKey)) return;
    TomFeatureFlagsServer.configure(
      provider.get(TomFeatureFlagsServer.configurationKey),
    );
  }

  /// The configuration key holding the idempotency-key settings — see
  /// [configureIdempotency].
  static const String idempotencyConfigurationKey = 'idempotency';

  /// Applies the [idempotencyConfigurationKey] map of [config] (the server
  /// configuration unless given) with [TomIdempotency.configure]: the store
  /// `@TomIdempotent` endpoints keep their keys in, and its retention. Without
  /// the key the in-memory store and its defaults stand, which holds on a
  /// single process only.
  static void configureIdempotency([TomServerConfigResourceProvider? config]) {
    final provider =
        config ?? TomServerConfigResourceProvider.getServerConfig();
    if (!provider.exists(idempotencyConfigurationKey)) return;
    TomIdempotency.configure(provider.get(idempotencyConfigurationKey));
  }

  /// Applies the [TomFieldEncryption.configurationKey] map of [config] (the
  /// server configuration unless given) with [TomFieldEncryption.configure]:
  /// the data-key table and the key-encryption keys `@TomEncrypted` columns
  /// are encrypted under. Their keys are usually `secret:` references, which
  /// [TomFieldEncryption.configure] resolves through the registered secrets
  /// providers.
  ///
  /// Called by [start], before anything reads an entity. Without the key no
  /// keyring is installed, and an encrypted column fails its first read or
  /// write (`field_encryption.not_configured`) rather than storing plaintext.
  static Future<void> configureFieldEncryption([
    TomServerConfigResourceProvider? config,
  ]) async {
    final provider =
        config ?? TomServerConfigResourceProvider.getServerConfig();
    if (!provider.exists(TomFieldEncryption.configurationKey)) return;
    await TomFieldEncryption.configure(
      provider.get(TomFieldEncryption.configurationKey),
    );
  }

  /// Applies the [TomServerIdentity.configurationKey] map of [config] (the
  /// server configuration unless given) with [TomServerIdentity.configure]:
  /// the server's identity key, read from its file (made at the first start)
  /// or supplied, which its clients pin and `/server-identity` proves.
  /// Called by [start] after [configureFieldEncryption], since the key may be
  /// wrapped by a key-encryption key a provider package registered. An
  /// identity the application installed stays; without the key the endpoint
  /// answers `404`.
  static Future<void> configureServerIdentity([
    TomServerConfigResourceProvider? config,
  ]) async {
    if (TomServerIdentity.current != null) return;
    final provider =
        config ?? TomServerConfigResourceProvider.getServerConfig();
    if (!provider.exists(TomServerIdentity.configurationKey)) return;
    await TomServerIdentity.configure(
      provider.get(TomServerIdentity.configurationKey),
    );
  }

  /// Applies the [TomPrivacy.configurationKey] map of [config] (the server
  /// configuration unless given) with [TomPrivacy.configure]: the subject-key
  /// table personal values in the audit trail are sealed with, so an erasure
  /// reaches them there. Called by [start] after [configureFieldEncryption],
  /// whose key-encryption keys wrap the subject keys. Without the key the
  /// trail records personal values as they are.
  static void configurePrivacy([TomServerConfigResourceProvider? config]) {
    final provider =
        config ?? TomServerConfigResourceProvider.getServerConfig();
    if (!provider.exists(TomPrivacy.configurationKey)) return;
    TomPrivacy.configure(provider.get(TomPrivacy.configurationKey));
  }

  /// Decides what the deployment makes of tenancy — [TomTenancyStartup.configure]
  /// with the server configuration (or [config]) and the migration root
  /// (`migrations.root`, else
  /// [TomBaseServerConfiguration.databaseMigrationsDirectory]): installs the
  /// tenancy the `tenancy` key describes unless the application installed one,
  /// runs a deployment with tenant tables and no tenancy as the implicit
  /// tenant `default`, and refuses the contradictions (`tenancy.start.*`,
  /// `tenancy.type.*`). Called by [start] before [migrateOnStart], which
  /// migrates every tenant of the tenancy it installed.
  Future<TomTenancyStartupReport> configureTenancy([
    TomServerConfigResourceProvider? config,
  ]) {
    final provider =
        config ?? TomServerConfigResourceProvider.getServerConfig();
    final migrations = provider.exists(TomDbMigrations.configurationKey)
        ? provider.get(TomDbMigrations.configurationKey)
        : null;
    final root = migrations is Map && migrations['root'] != null
        ? '${migrations['root']}'
        : configuration.databaseMigrationsDirectory;
    return TomTenancyStartup.configure(
      config: provider,
      migrationsRoot: root.isEmpty ? null : root,
    );
  }

  /// Runs [TomDbMigrations.migrateAll] when the server configuration's
  /// [TomDbMigrations.configurationKey] map (or [config]) says
  /// `onStart: true` — against its `root`, else
  /// [TomBaseServerConfiguration.databaseMigrationsDirectory]. Called by
  /// [start] before the transaction recovery, whose decision log lives in the
  /// system schema; the data sources, and the tenancy when there is one, are
  /// installed by then. A failure of the system schema fails the start; a
  /// failing tenant is recorded and the start goes on.
  Future<TomMigrationResult?> migrateOnStart([
    TomServerConfigResourceProvider? config,
  ]) async {
    final provider =
        config ?? TomServerConfigResourceProvider.getServerConfig();
    if (!provider.exists(TomDbMigrations.configurationKey)) return null;
    return TomDbMigrations.migrateOnStart(
      provider.get(TomDbMigrations.configurationKey),
      configuration.databaseMigrationsDirectory,
    );
  }

  /// Refuses the start unless the system schema serves this code —
  /// [TomDbMigrations.guardOnStart] with the server configuration's
  /// [TomDbMigrations.configurationKey] map (or [config]): behind the code
  /// (`db_migration.schema.system_behind`, after waiting when `onBehind:
  /// wait`) or ahead by a migration not marked expand
  /// (`db_migration.schema.system_ahead`). Runs when the migration root —
  /// `root`, else [TomBaseServerConfiguration.databaseMigrationsDirectory] —
  /// exists, unless `guard: false`. Called by [start] after [migrateOnStart].
  Future<TomSchemaVersionCheck?> guardSchemaOnStart([
    TomServerConfigResourceProvider? config,
  ]) async {
    final provider =
        config ?? TomServerConfigResourceProvider.getServerConfig();
    return TomDbMigrations.guardOnStart(
      provider.exists(TomDbMigrations.configurationKey)
          ? provider.get(TomDbMigrations.configurationKey)
          : null,
      configuration.databaseMigrationsDirectory,
    );
  }

  /// Applies the [TomTransactionRecovery.configurationKey] map of [config]
  /// (the server configuration unless given) with
  /// [TomTransactionRecovery.configure], and with `recoverOnStart` resolves
  /// the two-phase branches a dead process left prepared, before the server
  /// takes a request that could meet their locks. Called by [start]; the data
  /// sources are registered by then.
  static Future<TomRecoveryReport?> recoverTransactions([
    TomServerConfigResourceProvider? config,
  ]) async {
    final provider =
        config ?? TomServerConfigResourceProvider.getServerConfig();
    if (!provider.exists(TomTransactionRecovery.configurationKey)) return null;
    TomTransactionRecovery.configure(
      provider.get(TomTransactionRecovery.configurationKey),
    );
    if (!TomTransactionRecovery.recoverOnStart) return null;
    final report = await TomTransactionRecovery.recover();
    tomLog.info('Transaction recovery at start: $report');
    return report;
  }

  /// Applies [TomBaseServerConfiguration.logFormat]; see [applyLogFormat].
  void _configureLogging() => applyLogFormat(configuration.logFormat);

  /// Applies a `logFormat` setting — `text` or `json`.
  ///
  /// `json` replaces only the default console output with a
  /// [TomJsonLogOutput], so an application that installed an output of its
  /// own keeps it; `text` (or empty) changes nothing. An unrecognised value
  /// throws a [TomConfigurationException] keyed
  /// `configuration.log_format.unknown`, which stops the start: a log a
  /// collector cannot read is found at once, not when it is needed.
  static void applyLogFormat(String format) {
    switch (format.trim().toLowerCase()) {
      case '' || 'text':
        return;
      case 'json':
        if (tomLog.logOutput is TomConsoleLogOutput) {
          tomLog.logOutput = TomJsonLogOutput();
        }
      default:
        throw TomConfigurationException(
          'configuration.log_format.unknown',
          "logFormat '$format' is neither 'text' nor 'json'.",
          parameters: {'logFormat': format},
        );
    }
  }

  /// The exporter pushing metrics to the configured OTLP receiver, or `null`
  /// when [TomBaseServerConfiguration.otlpEndpoint] names none. Started by
  /// [start], and closed — with a final push — by the process shutdown.
  TomOtlpMetricsExporter? metricsExporter;

  /// Says once at start whether passwords and tokens are computed natively:
  /// a server that forgot `TomNativeCrypto.install()` (package
  /// tom_core_native_crypto) still works, at the pure-Dart cost, and this line
  /// is where an operator sees it. Then, when `installJwtSigning` installed
  /// the signing keys, signs and verifies a probe token
  /// ([selfTestJwtSigning]); a failure stops the start.
  void _logCryptoImplementation() {
    final argon2 = TomPasswordHasher.globalSettingArgon2Engine == null
        ? 'pure Dart'
        : 'native';
    final signing = TomJws.globalSettingSigner == null ? 'pure Dart' : 'native';
    tomLog.info(
      'Password hashing: $argon2; RS256/ES256 token signing: $signing.',
    );
    // A server that installed its signing keys proves them once: a key the
    // signer refuses, or whose public half does not verify, would refuse
    // every token it issues.
    if (TomJwtSigning.isInstalled) tomLog.info(selfTestJwtSigning());
  }

  void _startMetricsExport() {
    if (configuration.otlpEndpoint.isEmpty || metricsExporter != null) return;
    final appId = tomAppId;
    final exporter = TomOtlpMetricsExporter(
      transport: TomOtlpHttpTransport(
        endpoint: Uri.parse(configuration.otlpEndpoint),
        headers: TomOtlpHttpTransport.parseHeaders(configuration.otlpHeaders),
      ),
      resource: {'service.name': appId.isEmpty ? 'tom_server' : appId},
      interval: Duration(seconds: configuration.otlpMetricsIntervalSeconds),
    )..start();
    tomShutdownCleanup.addClosable(exporter);
    metricsExporter = exporter;
  }

  /// Refuses, or fills in the development pair and warns, when this server is
  /// about to serve TLS without its own key.
  ///
  /// A half counts as missing when it is unset or holds the development pair
  /// generated for this machine ([TomDevelopmentTls]):
  ///
  /// - **outside a development or test runtime** it throws
  ///   [TomDevelopmentTlsException], naming the fields at fault.
  ///   "Development" is decided by the runtime environment's flags, not its
  ///   name: [isDevelopmentOrTestRuntime], which is
  ///   `TomDevMode.permitsDevelopmentFallbacks` — the rule tom_crypto's
  ///   development keys follow. `TOM_DEV_MODE` does not relax it under a
  ///   production environment; `TomDevMode.enabled = true` set in code does.
  ///   Nothing is generated on the way out.
  /// - **inside one** each unset half is filled in from the development pair
  ///   of this user and machine (generated into `~/.tom/dev_keys/` on first
  ///   use), and it warns, every time.
  ///
  /// Silent when [TomBaseServerConfiguration.noSsl] is set (a proxy
  /// terminates TLS, or the server speaks plain HTTP): nothing is served over
  /// TLS, and a warning that does not apply is the kind that teaches an
  /// operator to ignore the ones that do.
  ///
  /// Called first in [start], before anything is configured, migrated or
  /// bound. Public and separate from it because `start()` binds a socket, so a
  /// property of the boot is otherwise unobservable; this one can be asked
  /// directly.
  void checkDevelopmentTlsMaterial() {
    if (configuration.noSsl) return;
    bool missing(String pem) =>
        pem.trim().isEmpty || TomDevelopmentTls.isDevelopmentMaterial(pem);
    final chainMissing = missing(configuration.certificateChain);
    final keyMissing = missing(configuration.privateKey);
    if (!chainMissing && !keyMissing) return;

    if (!isDevelopmentOrTestRuntime()) {
      throw TomDevelopmentTlsException([
        if (chainMissing) 'certificateChain',
        if (keyMissing) 'privateKey',
      ]);
    }

    final pair = TomDevelopmentTls.current;
    if (configuration.certificateChain.trim().isEmpty) {
      configuration.certificateChain = pair.certificateChain;
    }
    if (configuration.privateKey.trim().isEmpty) {
      configuration.privateKey = pair.privateKey;
    }
    final defaulted = <String>[
      if (chainMissing) 'certificate chain',
      if (keyMissing) 'private key',
    ];
    tomLog.warn(
      'TLS is enabled and the ${defaulted.join(' and the ')} '
      '${defaulted.length == 1 ? 'is' : 'are'} the development pair generated '
      'for this machine (${TomDevelopmentKeys.directory ?? '~/.tom/dev_keys'}): '
      'a self-signed localhost certificate no client trusts unless told to; '
      'allowed only because this is a development or test runtime, and refused '
      'anywhere else. Set certificateChain and privateKey for any deployment '
      'that is not a local development machine.',
    );
  }

  /// Logs one warning at every boot whose process may take development
  /// fallbacks ([isDevelopmentOrTestRuntime]), naming why
  /// ([developmentFallbackReason]); silent otherwise.
  ///
  /// The fallbacks — signing with the development keys, serving the
  /// development TLS pair, both generated for this machine — are each
  /// announced when taken; this
  /// line says at the start that they are permitted at all, and what follows
  /// for readiness: the framework's `GET /ready` answers `503` unless
  /// [TomBaseServerConfiguration.readyWithDevelopmentFallbacks] is set. The
  /// reason goes to the log only, never on the wire.
  ///
  /// Called by [start] right after [checkDevelopmentTlsMaterial]. Public and
  /// separate from it for the reason [checkDevelopmentTlsMaterial] is.
  void logDevelopmentFallbacks() {
    final reason = developmentFallbackReason();
    if (reason == null) return;
    final readiness = !configuration.frameworkReadiness
        ? 'the framework readiness is off'
        : configuration.readyWithDevelopmentFallbacks
        ? 'GET /ready answers ready all the same '
              '(readyWithDevelopmentFallbacks)'
        : 'GET /ready answers 503, so an orchestrator sends this server no '
              'traffic (set readyWithDevelopmentFallbacks for a local cluster)';
    tomLog.warn(
      'Development fallbacks are permitted: $reason. This server may sign '
      'tokens with the development keys and serve the development TLS pair '
      'generated for this machine; $readiness. Never run a real deployment '
      'this way.',
    );
  }

  /// Warns when this server is about to serve with resource-key grants
  /// unenforced, outside a development or test environment.
  ///
  /// Enforcement ([TomResourceKeyProtection.globalSettingProtectionDefault],
  /// setting `tom.protection.resourceKeys`) is off by default, deliberately:
  /// turning it on refuses every endpoint without an access declaration and
  /// blanks every protected value nobody holds a grant for, which an
  /// application that has not configured grants yet cannot survive. The cost
  /// of that default is a production deployment that never switches it on, and
  /// whose grants are therefore decorative. The boot says so instead of
  /// refusing: nothing changes, and a deployment that reads its logs has been
  /// told which setting to change.
  ///
  /// Silent in a development or test environment, where the open default is
  /// the point, and when enforcement is on.
  ///
  /// Public and separate from [start] for the reason
  /// [checkDevelopmentTlsMaterial] is: `start()` binds a socket and returns
  /// nothing observable about its boot.
  void warnOnUnenforcedResourceKeys() {
    if (TomResourceKeyProtection.globalSettingProtectionDefault) return;
    if (isDevelopmentOrTestRuntime()) return;
    tomLog.warn(
      'Resource-key grants are not enforced: '
      'tom.protection.resourceKeys is off, so every endpoint without an access '
      'declaration is open and every protected value is shown, whatever the '
      'caller holds. Set tom.protection.resourceKeys=true (a define or an '
      'argument) once grants are configured, or run under a development or '
      'test environment to silence this warning.',
    );
  }

  /// Logs the deployment in as itself, before the socket is bound.
  ///
  /// The ordering is load-bearing. The server principal caps every user's
  /// grants (`min(user, server)`), so binding the socket first would open a
  /// window in which requests are served *uncapped* — the one direction in which
  /// getting it wrong grants access rather than denying it.
  ///
  /// Does nothing when the deployment configured no service credential, which
  /// is the default: such a server binds with no principal installed and caps
  /// nothing.
  /// A *configured* deployment that cannot log in aborts the start: the error is
  /// logged and rethrown, so the socket is never bound. Starting anyway would
  /// mean running uncapped after explicitly asking to be capped.
  Future<void> _installServerPrincipal() async {
    try {
      await TomServerSelfLogin.loginAndInstall(configuration);
    } on TomServerSelfLoginException catch (e) {
      tomLog.error(
        'Server self-login failed — refusing to bind the socket: '
        '${e.defaultUserMessage}',
      );
      rethrow;
    }
  }
}
