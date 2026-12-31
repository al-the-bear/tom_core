// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Identity tokens: JSON Web Tokens a platform signs about a workload
/// (Google's identity tokens, Entra ID's managed-identity tokens, Kubernetes'
/// projected service-account tokens), verified against the platform's JSON
/// Web Key Set.
///
/// [TomJsonWebKeySet] fetches and caches a key set; [TomIdentityTokenCheck]
/// verifies a token's signature (RS256 or ES256) and its issuer, audience and
/// times, with a clock skew, and answers its claims. The platform verifiers
/// build on these.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart' as pc;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'workload_identity.dart';

/// One key of a [TomJsonWebKeySet]: an RSA or a P-256 public key.
class TomJsonWebKey {
  TomJsonWebKey._(this.keyId, this._rsa, this._ec);

  /// The key in [jwk] (`kty` `RSA` with `n` and `e`, or `EC` on `P-256` with
  /// `x` and `y`); `null` for any other key, which a token is never verified
  /// with.
  static TomJsonWebKey? fromJson(Map<String, Object?> jwk) {
    final kid = jwk['kid'] is String ? jwk['kid'] as String : null;
    final use = jwk['use'];
    if (use != null && use != 'sig') return null;
    try {
      if (jwk['kty'] == 'RSA') {
        final n = _unsigned(jwk['n']);
        final e = _unsigned(jwk['e']);
        if (n == null || e == null) return null;
        return TomJsonWebKey._(kid, pc.RSAPublicKey(n, e), null);
      }
      if (jwk['kty'] == 'EC' && jwk['crv'] == 'P-256') {
        final x = _unsigned(jwk['x']);
        final y = _unsigned(jwk['y']);
        if (x == null || y == null) return null;
        final domain = pc.ECDomainParameters('prime256v1');
        final point = domain.curve.createPoint(x, y);
        return TomJsonWebKey._(kid, null, pc.ECPublicKey(point, domain));
      }
    } on Object {
      return null;
    }
    return null;
  }

  /// The RSA public key with [modulus] and [exponent] (e.g. from a
  /// certificate), with [keyId].
  factory TomJsonWebKey.rsa(BigInt modulus, BigInt exponent, {String? keyId}) =>
      TomJsonWebKey._(keyId, pc.RSAPublicKey(modulus, exponent), null);

  /// The key's `kid`, or `null`.
  final String? keyId;

  final pc.RSAPublicKey? _rsa;
  final pc.ECPublicKey? _ec;

  /// Whether this key verifies tokens of JOSE algorithm [alg].
  bool supports(String alg) =>
      (alg == 'RS256' && _rsa != null) || (alg == 'ES256' && _ec != null);

  /// Whether [signature] over [message] verifies under this key with [alg]
  /// (`RS256`: RSASSA-PKCS1-v1_5 with SHA-256; `ES256`: ECDSA P-256 with
  /// SHA-256, the signature `r ‖ s`, 32 bytes each).
  bool verify(String alg, Uint8List message, Uint8List signature) {
    try {
      if (alg == 'RS256' && _rsa != null) {
        final signer = pc.RSASigner(pc.SHA256Digest(), '0609608648016503040201')
          ..init(false, pc.PublicKeyParameter<pc.RSAPublicKey>(_rsa));
        return signer.verifySignature(message, pc.RSASignature(signature));
      }
      if (alg == 'ES256' && _ec != null && signature.length == 64) {
        final signer = pc.ECDSASigner(pc.SHA256Digest())
          ..init(false, pc.PublicKeyParameter<pc.ECPublicKey>(_ec));
        return signer.verifySignature(
          message,
          pc.ECSignature(
            _toBigInt(signature.sublist(0, 32)),
            _toBigInt(signature.sublist(32)),
          ),
        );
      }
    } on Object {
      return false;
    }
    return false;
  }

  static BigInt? _unsigned(Object? base64url) {
    if (base64url is! String || base64url.isEmpty) return null;
    return _toBigInt(base64Url.decode(base64Url.normalize(base64url)));
  }

  static BigInt _toBigInt(List<int> bytes) {
    var result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b);
    }
    return result;
  }
}

/// A platform's JSON Web Key Set: fetched from [uri] (or found through an
/// OpenID Provider's discovery document), cached for [cacheFor], fetched
/// again — at most every [refetchAfter] — when a token names a key it does
/// not hold, so a rotated key is picked up without a restart.
class TomJsonWebKeySet {
  /// The key set at [uri]. [headers] go with every fetch (a Kubernetes API
  /// server's bearer token); [clock] defaults to `tomNow`.
  TomJsonWebKeySet(
    Uri uri, {
    http.Client? httpClient,
    Map<String, String> headers = const {},
    DateTime Function()? clock,
    this.cacheFor = const Duration(hours: 1),
    this.refetchAfter = const Duration(seconds: 30),
  }) : _uri = uri,
       _discovery = null,
       _http = httpClient ?? TomResilientClient(),
       _headers = headers,
       _clock = clock ?? tomNow,
       _fixed = null;

  /// The key set an OpenID Provider [issuer] names in its discovery
  /// document (`<issuer>/.well-known/openid-configuration`, `jwks_uri`).
  TomJsonWebKeySet.discover(
    String issuer, {
    http.Client? httpClient,
    Map<String, String> headers = const {},
    DateTime Function()? clock,
    this.cacheFor = const Duration(hours: 1),
    this.refetchAfter = const Duration(seconds: 30),
  }) : _uri = null,
       _discovery = Uri.parse(
         '${issuer.endsWith('/') ? issuer.substring(0, issuer.length - 1) : issuer}'
         '/.well-known/openid-configuration',
       ),
       _http = httpClient ?? TomResilientClient(),
       _headers = headers,
       _clock = clock ?? tomNow,
       _fixed = null;

  /// A key set that is never fetched: [keys] as JWKs (a key set an operator
  /// configured, a test's).
  TomJsonWebKeySet.fixed(List<Map<String, Object?>> keys)
    : _uri = null,
      _discovery = null,
      _http = null,
      _headers = const {},
      _clock = tomNow,
      cacheFor = Duration.zero,
      refetchAfter = Duration.zero,
      _fixed = [for (final k in keys) ?TomJsonWebKey.fromJson(k)];

  /// How long a fetched key set is used before it is fetched again.
  final Duration cacheFor;

  /// The least time between two fetches for an unknown key id.
  final Duration refetchAfter;

  Uri? _uri;
  final Uri? _discovery;
  final http.Client? _http;
  final Map<String, String> _headers;
  final DateTime Function() _clock;
  final List<TomJsonWebKey>? _fixed;

  List<TomJsonWebKey>? _keys;
  DateTime? _fetchedAt;

  /// How often the key set was fetched.
  int fetches = 0;

  /// The key a token with header `kid` [keyId] and algorithm [alg] is
  /// verified with, or `null` when the set holds none. A token without `kid`
  /// is matched only when the set holds exactly one key for [alg].
  ///
  /// Throws [TomWorkloadIdentityException] (`unavailable`, for [platform])
  /// when the key set cannot be fetched.
  Future<TomJsonWebKey?> keyFor(
    String? keyId,
    String alg, {
    String platform = 'oidc',
  }) async {
    final fixed = _fixed;
    if (fixed != null) return _pick(fixed, keyId, alg);
    final now = _clock();
    final fetchedAt = _fetchedAt;
    if (_keys == null ||
        fetchedAt == null ||
        !now.isBefore(fetchedAt.add(cacheFor))) {
      await _fetch(platform);
    }
    var key = _pick(_keys!, keyId, alg);
    if (key == null && !now.isBefore(_fetchedAt!.add(refetchAfter))) {
      await _fetch(platform);
      key = _pick(_keys!, keyId, alg);
    }
    return key;
  }

  static TomJsonWebKey? _pick(
    List<TomJsonWebKey> keys,
    String? keyId,
    String alg,
  ) {
    final usable = keys.where((k) => k.supports(alg)).toList();
    if (keyId == null) return usable.length == 1 ? usable.single : null;
    for (final key in usable) {
      if (key.keyId == keyId) return key;
    }
    return null;
  }

  Future<void> _fetch(String platform) async {
    final uri = _uri ?? await _discover(platform);
    final json = await _getJson(uri, platform);
    final list = json['keys'];
    if (list is! List) {
      throw TomWorkloadIdentityException.unavailable(
        platform,
        'The key set at $uri holds no keys.',
      );
    }
    _keys = [
      for (final k in list)
        if (k is Map) ?TomJsonWebKey.fromJson(k.cast<String, Object?>()),
    ];
    _fetchedAt = _clock();
    fetches++;
  }

  Future<Uri> _discover(String platform) async {
    final json = await _getJson(_discovery!, platform);
    final jwks = json['jwks_uri'];
    if (jwks is! String || jwks.isEmpty) {
      throw TomWorkloadIdentityException.unavailable(
        platform,
        'The discovery document at $_discovery names no jwks_uri.',
      );
    }
    return _uri = Uri.parse(jwks);
  }

  Future<Map<String, Object?>> _getJson(Uri uri, String platform) async {
    final http.Response response;
    try {
      response = await _http!
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 10));
    } on Object catch (e) {
      throw TomWorkloadIdentityException.unavailable(
        platform,
        'The key set at $uri cannot be reached.',
        rootException: e,
      );
    }
    if (response.statusCode != 200) {
      throw TomWorkloadIdentityException.unavailable(
        platform,
        'The key set at $uri answered ${response.statusCode}.',
        statusCode: response.statusCode,
      );
    }
    try {
      final json = jsonDecode(response.body);
      if (json is Map<String, Object?>) return json;
    } on FormatException {
      // Answered below.
    }
    throw TomWorkloadIdentityException.unavailable(
      platform,
      'The answer at $uri is no JSON object.',
    );
  }

  /// Releases the HTTP client.
  void close() => _http?.close();
}

/// The checks of an identity token: whose keys sign it, which issuers and
/// audiences are accepted, and how much clock skew is forgiven.
class TomIdentityTokenCheck {
  /// A check of tokens signed by [keys], issued by one of [issuers], for one
  /// of [audiences] (an empty set accepts none: an identity token is always
  /// meant for someone). [skew] is forgiven on `exp`, `nbf` and `iat`;
  /// [maxLifetime], when set, refuses a token whose `exp` is further than
  /// that past its `iat`.
  TomIdentityTokenCheck({
    required this.platform,
    required this.keys,
    required this.issuers,
    required this.audiences,
    this.skew = const Duration(seconds: 60),
    this.maxLifetime,
    DateTime Function()? clock,
  }) : _clock = clock ?? tomNow;

  /// The platform named in refusals.
  final String platform;

  /// The signing keys.
  final TomJsonWebKeySet keys;

  /// The accepted `iss` values.
  final Set<String> issuers;

  /// The accepted `aud` values: the token's `aud` must hold one.
  final Set<String> audiences;

  /// The clock skew forgiven.
  final Duration skew;

  /// The longest lifetime accepted, or `null`.
  final Duration? maxLifetime;

  final DateTime Function() _clock;

  /// The JOSE algorithms accepted.
  static const Set<String> algorithms = {'RS256', 'ES256'};

  /// The time the check reads.
  DateTime now() => _clock();

  /// The claims of [token], verified.
  ///
  /// Throws [TomWorkloadIdentityException]: `malformed` when it is no JWT;
  /// `refused` with reason `algorithm`, `key`, `signature`, `issuer`,
  /// `audience`, `expired`, `not_yet_valid`, `issued_in_future` or
  /// `lifetime`; `unavailable` when the key set cannot be fetched.
  Future<Map<String, Object?>> verify(String token) async {
    final parts = token.trim().split('.');
    if (parts.length != 3) {
      throw TomWorkloadIdentityException.malformed(
        platform,
        'The identity token is no JWT.',
      );
    }
    final header = _decodePart(parts[0]);
    final claims = _decodePart(parts[1]);
    final Uint8List signature;
    try {
      signature = base64Url.decode(base64Url.normalize(parts[2]));
    } on FormatException catch (e) {
      throw TomWorkloadIdentityException.malformed(
        platform,
        'The identity token\'s signature is no base64url.',
        rootException: e,
      );
    }
    final alg = header['alg'];
    if (alg is! String || !algorithms.contains(alg)) {
      throw _refused('algorithm', 'The token\'s algorithm $alg is refused.');
    }
    final kid = header['kid'] is String ? header['kid'] as String : null;
    final key = await keys.keyFor(kid, alg, platform: platform);
    if (key == null) {
      throw _refused('key', 'No key of the issuer\'s key set signs it.');
    }
    final message = Uint8List.fromList(ascii.encode('${parts[0]}.${parts[1]}'));
    if (!key.verify(alg, message, signature)) {
      throw _refused('signature', 'The token\'s signature does not verify.');
    }
    checkClaims(claims);
    return claims;
  }

  /// The issuer, audience and time checks of [claims] (already authentic).
  void checkClaims(Map<String, Object?> claims) {
    final iss = claims['iss'];
    if (iss is! String || !issuers.contains(iss)) {
      throw _refused('issuer', 'The token\'s issuer $iss is not accepted.');
    }
    final aud = claims['aud'];
    final auds = aud is String
        ? [aud]
        : aud is List
        ? aud.whereType<String>().toList()
        : const <String>[];
    if (!auds.any(audiences.contains)) {
      throw _refused('audience', 'The token is meant for $auds, not for us.');
    }
    final now = _clock();
    final exp = _time(claims['exp']);
    if (exp == null || !now.isBefore(exp.add(skew))) {
      throw _refused('expired', 'The token has expired.');
    }
    final nbf = _time(claims['nbf']);
    if (nbf != null && now.isBefore(nbf.subtract(skew))) {
      throw _refused('not_yet_valid', 'The token is not valid yet.');
    }
    final iat = _time(claims['iat']);
    if (iat != null && now.isBefore(iat.subtract(skew))) {
      throw _refused('issued_in_future', 'The token is issued in the future.');
    }
    final lifetime = maxLifetime;
    if (lifetime != null && iat != null && exp.difference(iat) > lifetime) {
      throw _refused('lifetime', 'The token lives longer than $lifetime.');
    }
  }

  /// The `exp` of [claims].
  static DateTime expiryOf(Map<String, Object?> claims) =>
      _time(claims['exp'])!;

  static DateTime? _time(Object? seconds) => seconds is num
      ? DateTime.fromMillisecondsSinceEpoch(
          (seconds * 1000).round(),
          isUtc: true,
        )
      : null;

  TomWorkloadIdentityException _refused(String reason, String message) =>
      TomWorkloadIdentityException.refused(platform, reason, message);

  Map<String, Object?> _decodePart(String part) {
    try {
      final json = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(part))),
      );
      if (json is Map<String, Object?>) return json;
    } on Object catch (e) {
      throw TomWorkloadIdentityException.malformed(
        platform,
        'The identity token does not decode.',
        rootException: e,
      );
    }
    throw TomWorkloadIdentityException.malformed(
      platform,
      'The identity token\'s parts are no JSON objects.',
    );
  }
}

/// A claim of [claims] at [path] (`['google', 'compute_engine',
/// 'project_id']`; a list, since claim names hold dots: `kubernetes.io`) as
/// text, or `null`.
String? tomClaimAt(Map<String, Object?> claims, List<String> path) {
  Object? value = claims;
  for (final segment in path) {
    if (value is! Map) return null;
    value = value[segment];
  }
  return value is String
      ? value
      : value is num || value is bool
      ? '$value'
      : null;
}
