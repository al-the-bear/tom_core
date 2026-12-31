/// The signature of an upstream OpenID Connect provider's `id_token`, verified
/// against the provider's JSON Web Key Set before a single claim is read.
///
/// [TomOAuthIdTokenVerifier] reads the token's header, refuses `none`, every
/// symmetric algorithm and anything else outside RS256 and ES256, finds the key
/// the header's `kid` names in the provider's key set
/// ([TomOAuthProviderConfig.jwksUri]) and verifies the signature over the
/// token's first two segments. Only then are the claims decoded.
///
/// The key set is fetched through the flow's [TomOAuthTokenTransport] — over
/// the outbound HTTP client, so the configured proxy and address guard apply —
/// and kept per transport and key-set address in a [TomJsonWebKeySet]: used for
/// an hour, and fetched again, at most every 30 seconds, when a token names a
/// key the cached set does not hold, so a rotated provider key is picked up
/// without a restart and a stream of tokens naming unknown keys cannot turn
/// every sign-in into a fetch.
///
/// | Key | Meaning |
/// | --- | ------- |
/// | `oauth.flow.malformed_id_token` | Not three segments, or a header that is no JSON object. |
/// | `oauth.flow.id_token_algorithm_refused` | `alg` is `none`, symmetric (`HS*`), or not RS256 / ES256; or the header names a `crit` extension. |
/// | `oauth.flow.no_jwks_uri` | The provider names no key set, so no `id_token` of it can be believed. |
/// | `oauth.flow.jwks_unavailable` | The key set cannot be fetched or read. |
/// | `oauth.flow.id_token_key_unknown` | No key of the set matches the token's `kid` and `alg`, also after fetching the set again. |
/// | `oauth.flow.id_token_signature_invalid` | The signature does not verify under the key. |
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';

import 'oauth_flow.dart';
import 'oauth_provider.dart';

/// Verifies the signature of a provider's `id_token` — see the library
/// documentation.
class TomOAuthIdTokenVerifier {
  /// A verifier fetching key sets through [transport].
  TomOAuthIdTokenVerifier(this.transport);

  /// The HTTP seam the key sets are fetched through.
  final TomOAuthTokenTransport transport;

  /// The JOSE algorithms an `id_token` may be signed with.
  static const Set<String> algorithms = {'RS256', 'ES256'};

  /// The key sets, per transport and key-set address. Per transport so a test
  /// installing its own stub provider never reads another test's keys.
  static final Expando<Map<String, TomJsonWebKeySet>> _keySets = Expando(
    'TomOAuthIdTokenVerifier key sets',
  );

  /// Forgets every cached key set (tests).
  static void resetCache(TomOAuthTokenTransport transport) =>
      _keySets[transport] = null;

  /// Verifies [idToken]'s signature under [provider]'s key set; throws a
  /// [TomOAuthException] unless it does.
  Future<void> verify(TomOAuthProviderConfig provider, String idToken) async {
    final segments = idToken.split('.');
    if (segments.length != 3 || segments.any((s) => s.isEmpty)) {
      throw TomOAuthException(
        'oauth.flow.malformed_id_token',
        "The id_token from provider '${provider.id}' is not a signed JWT: "
            'it needs a header, a payload and a signature.',
      );
    }
    final header = _header(provider, segments.first);
    final alg = header['alg'];
    if (alg is! String || !algorithms.contains(alg) || header['crit'] != null) {
      throw TomOAuthException(
        'oauth.flow.id_token_algorithm_refused',
        "The id_token from provider '${provider.id}' is signed with "
            "'$alg'${header['crit'] != null ? ' and names critical extensions' : ''}; "
            'only ${algorithms.join(' and ')} are accepted.',
        parameters: {'provider': provider.id, 'algorithm': '$alg'},
      );
    }
    final jwksUri = provider.jwksUri;
    if (jwksUri == null || jwksUri.isEmpty) {
      throw TomOAuthException(
        'oauth.flow.no_jwks_uri',
        "Provider '${provider.id}' names no jwksUri, so the signature of its "
            'id_token cannot be verified.',
        parameters: {'provider': provider.id},
      );
    }
    final kid = header['kid'] is String ? header['kid'] as String : null;
    final TomJsonWebKey? key;
    try {
      key = await _keySetFor(jwksUri).keyFor(kid, alg);
    } on TomWorkloadIdentityException catch (error) {
      throw TomOAuthException(
        'oauth.flow.jwks_unavailable',
        "The key set of provider '${provider.id}' at $jwksUri cannot be "
            'read: ${error.defaultUserMessage}',
        parameters: {'provider': provider.id, 'url': jwksUri},
        rootException: error,
      );
    }
    if (key == null) {
      throw TomOAuthException(
        'oauth.flow.id_token_key_unknown',
        "The id_token from provider '${provider.id}' names the key "
            "'${kid ?? '(none)'}', which its key set does not hold for $alg.",
        parameters: {'provider': provider.id, 'kid': kid ?? ''},
      );
    }
    final Uint8List signature;
    try {
      signature = base64Url.decode(base64Url.normalize(segments[2]));
    } on FormatException {
      throw _invalidSignature(provider);
    }
    final message = Uint8List.fromList(
      ascii.encode('${segments[0]}.${segments[1]}'),
    );
    if (!key.verify(alg, message, signature)) throw _invalidSignature(provider);
  }

  TomJsonWebKeySet _keySetFor(String jwksUri) {
    final sets = _keySets[transport] ??= {};
    return sets[jwksUri] ??= TomJsonWebKeySet(
      Uri.parse(jwksUri),
      httpClient: _TransportClient(transport),
      headers: const {'Accept': 'application/json'},
    );
  }

  static Map<String, Object?> _header(
    TomOAuthProviderConfig provider,
    String segment,
  ) {
    Object? decoded;
    try {
      decoded = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(segment))),
      );
    } on FormatException {
      decoded = null;
    }
    if (decoded is! Map) {
      throw TomOAuthException(
        'oauth.flow.malformed_id_token',
        "The id_token header from provider '${provider.id}' is not a JSON "
            'object.',
      );
    }
    return decoded.map((key, value) => MapEntry('$key', value));
  }

  static TomOAuthException _invalidSignature(TomOAuthProviderConfig provider) =>
      TomOAuthException(
        'oauth.flow.id_token_signature_invalid',
        "The signature of the id_token from provider '${provider.id}' does not "
            'verify under its key set.',
        parameters: {'provider': provider.id},
      );
}

/// A `package:http` client whose `GET`s go through a
/// [TomOAuthTokenTransport], so a [TomJsonWebKeySet] fetches over the same
/// seam as the rest of the flow. A transport answers only a success; its
/// failure propagates and the key set reports the set unavailable.
class _TransportClient extends http.BaseClient {
  _TransportClient(this.transport);

  final TomOAuthTokenTransport transport;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = await transport.getJson(request.url, request.headers);
    final bytes = utf8.encode(body);
    return http.StreamedResponse(
      Stream.value(bytes),
      200,
      contentLength: bytes.length,
      request: request,
      headers: const {'content-type': 'application/json'},
    );
  }
}
