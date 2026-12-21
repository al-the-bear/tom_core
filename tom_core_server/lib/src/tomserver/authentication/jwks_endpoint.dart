/// Publishes this deployment's token verification keys as a JSON Web Key Set.
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../endpoints/endpoint_annotation.dart';
import 'jwt_keys.dart';
import 'tenant_issuers.dart';

/// The `GET /.well-known/jwks.json` endpoint (RFC 7517, at the path OpenID
/// Connect discovery points to).
///
/// Publishes the public half of every key a token of this deployment may be
/// verified with — the signing key and the retired keys still verifying — so
/// any JWT library, API gateway or other service can verify this deployment's
/// tokens without being given a key. Each key carries the `kid` its tokens
/// name, which is how a verifier that caches the set picks the right key
/// through a rotation.
///
/// Public by design: the set holds public keys only. A deployment signing with
/// HS256 has no public key, and the endpoint answers `404`.
@tomReflector
@tomService
abstract class TomJwksService {
  /// The JSON Web Key Set, as `application/jwk-set+json`, cacheable for five
  /// minutes; `404` under HS256.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.get],
    uri: "/.well-known/jwks.json",
    produces: TomMimeType.json,
    logRequests: false,
  )
  Future<Response> jwks();
}

/// The default [TomJwksService]: answers from [TomJwtSigning.current].
@tomReflector
@tomComponent
class TomJwksServer implements TomJwksService {
  /// How long a verifier may cache the set. Short enough that a key added for
  /// a rotation is seen well before the old key stops verifying.
  static const Duration cacheFor = Duration(minutes: 5);

  @override
  Future<Response> jwks() async => responseFor(TomJwtSigning.current);

  /// The response publishing [signing]'s keys.
  static Response responseFor(TomJwtSigning signing) {
    final set = signing.jwks;
    if (set == null) {
      return _notFound(
        'This deployment signs with ${signing.algorithm.jwtName} and '
        'publishes no keys.',
      );
    }
    return keySetResponse(set);
  }

  /// [set] as `application/jwk-set+json`, cacheable for [cacheFor].
  static Response keySetResponse(Map<String, Object?> set) => Response.ok(
    jsonEncode(set),
    headers: {
      TomHeader.contentType: 'application/jwk-set+json',
      'cache-control': 'public, max-age=${cacheFor.inSeconds}',
    },
  );
}

Response _notFound(String message) => Response.notFound(
  message,
  headers: {TomHeader.contentType: TomMimeType.plainText.toHeaderValue()},
);

/// The `GET /t/<segment>/.well-known/jwks.json` endpoint: the JSON Web Key
/// Set of the tenant [TomTenantIssuers] gives its own issuer, under the path
/// its issuer names.
///
/// `<segment>` is the tenant's path segment, as `TomTenantPathResolver` with
/// its default prefix `t` reads it; a deployment whose issuers use another
/// path publishes [TomTenantJwksServer.responseFor] under a route of its own.
/// Publishes the tenant's next key (ahead of a rotation), its active key and
/// its retired keys still within their window — public keys only, never a
/// session-only key ([TomSessionSigningKeys]). `404` for a segment that names
/// no tenant, and when no tenant issuers are installed.
@tomReflector
@tomService
abstract class TomTenantJwksService {
  /// The tenant's JSON Web Key Set, as `application/jwk-set+json`, cacheable
  /// for five minutes.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.get],
    uri: "/t/<segment>/.well-known/jwks.json",
    produces: TomMimeType.json,
    logRequests: false,
  )
  Future<Response> jwks(String segment);
}

/// The default [TomTenantJwksService]: answers from
/// [TomTenantIssuers.current].
@tomReflector
@tomComponent
class TomTenantJwksServer implements TomTenantJwksService {
  @override
  Future<Response> jwks(String segment) =>
      responseFor(TomTenantIssuers.current, segment);

  /// The response publishing the keys of the tenant [segment] names.
  static Future<Response> responseFor(
    TomTenantIssuers? issuers,
    String segment,
  ) async {
    final tenant = issuers?.tenantOfSegment(segment);
    if (issuers == null ||
        tenant == null ||
        issuers.issuerFor(tenant) == null) {
      return _notFound('No tenant issuer publishes keys here.');
    }
    return TomJwksServer.keySetResponse(await issuers.jwksFor(tenant));
  }
}
