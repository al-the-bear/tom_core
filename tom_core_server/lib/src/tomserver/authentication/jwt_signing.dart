/// Turns a server's configured JWT settings into the process-wide token
/// signing, verifies inbound bearer tokens against it, and refuses to hand a
/// deployment development keys outside development.
///
/// [installJwtSigning] reads the configuration; [verifyBearerToken] is the
/// inbound check; the keys themselves are `jwt_keys.dart`'s, and the JSON Web
/// Key Set that publishes them is `jwks_endpoint.dart`'s.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../configuration/base_server_configuration.dart';
import '../configuration/runtime_environment.dart';
import '../little_things/server_exception.dart';
import 'jwt_keys.dart';
import 'tenant_issuers.dart';

/// A server would have signed tokens with key material it did not configure.
///
/// Raised by [installJwtSigning] when one or more of the JWT configuration
/// fields is unset outside a development or test environment. `parameters`
/// carries `fields`, the comma-separated names of the fields that fell back, so
/// a handler can report them without parsing the message.
///
/// [clientThrow] is `false`: the message names configuration fields of this
/// deployment, which is operator-facing detail and no business of a caller.
/// Nothing is expected to catch this — it is raised during boot, before a
/// socket is bound, precisely so that the failure is a server that did not
/// start rather than a server that started insecurely.
class TomSigningKeyException extends TomServerException {
  /// Creates the refusal for the unconfigured [fields].
  TomSigningKeyException(List<String> fields)
    : super(
        'jwt.signing.key.unconfigured',
        'The server would sign tokens with development keys, a fallback '
            'generated for development that no deployment chose. Configure '
            '${fields.join(', ')} — as '
            'environment variables, ${fields.map(_environmentNameOf).join(', ')} '
            '— or run under a development or test environment.',
        parameters: {'fields': fields.join(', ')},
        clientThrow: false,
      );
}

/// Thrown at start when the installed signing key cannot sign a token that
/// verifies: the server would refuse every token it issues.
class TomSigningSelfTestException extends TomServerException {
  /// Creates the refusal; [reason] says what failed, [cause] the error.
  TomSigningSelfTestException(String reason, {Object? cause})
    : super(
        'jwt.signing.self_test_failed',
        'The configured token signing key failed its self-test: $reason',
        parameters: {'reason': reason},
        rootException: cause,
        clientThrow: false,
      );
}

/// Signs a probe token with the installed signing key, through the signer
/// real tokens take (a native one when installed), and verifies it as a
/// presented bearer token is verified; answers the line `TomServer.start`
/// logs.
///
/// A key a signer refuses, or whose derived public key does not verify its
/// signatures, fails here, at start, instead of failing every login. Throws
/// [TomSigningSelfTestException]; a server that only verifies (no signing
/// key) answers without signing.
String selfTestJwtSigning() {
  final signing = TomJwtSigning.current;
  final algorithm = signing.algorithm.jwtName;
  if (!signing.canSign) return 'Token signing self-test: verify only.';
  final implementation = TomJws.globalSettingSigner == null
      ? 'pure Dart'
      : 'native';
  final String token;
  try {
    token = TomServerJwtToken({
      'sub': 'tom-signing-self-test',
    }, audience: signing.audience).getJWT(signing.issuer);
  } on Object catch (error) {
    throw TomSigningSelfTestException(
      '$algorithm signing ($implementation) failed: '
      '${_reasonWithoutTheToken(error)}',
      cause: error,
    );
  }
  if (verifyBearerToken(token, decrypt: false) == null) {
    throw TomSigningSelfTestException(
      'a token signed with $algorithm ($implementation) does not verify with '
      "the key's public half; see the warning above",
    );
  }
  return 'Token signing self-test passed: $algorithm, $implementation.';
}

/// Spells [fieldName] the way an environment variable naming it is written.
///
/// The inverse of `TomArgs.fieldNameOf`, used only to make the refusal
/// actionable: an operator reads the message in a deployment's log, where the
/// variable name is what they can act on and the Dart field name is not.
String _environmentNameOf(String fieldName) => fieldName
    .replaceAllMapped(RegExp('[A-Z]'), (m) => '_${m[0]}')
    .toUpperCase();

/// Returns [value] when it holds something, or null when it is absent or blank.
///
/// A blank value is treated as absent because that is what an unfilled variable
/// produces: `JWT_SHARED_SECRET_KEY=` in a `.env` file yields the empty string,
/// and an empty HMAC secret is not a secret. Accepting it would let the guard
/// below pass on exactly the mistake it exists to catch.
String? _configured(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// Builds this process's token signing from [configuration], installs it —
/// as [TomJwtSigning.current] and as
/// [TomJwtConfiguration.defaultSignConfiguration] — and returns the latter.
///
/// ## What is read
///
/// - **The algorithm**, `jwtAlgorithm`: RS256 when unset, ES256, EdDSA
///   (Ed25519) or HS256.
/// - **The signing key.** RS256/ES256/EdDSA read the private key from the PEM file
///   at `jwtSigningKeyFile`; its id (`kid`) is the RFC 7638 thumbprint of its
///   public key, so every server derives the same id from the same key. HS256
///   signs with `jwtSharedSecretKey`.
/// - **The retired keys**, `jwtVerificationKeyFiles`: public keys that still
///   verify. Rotating means configuring the new private key and moving the old
///   public key here until the tokens it signed have expired. A server with
///   verification keys and no signing key only verifies, and refuses to issue
///   ([TomJwtSigning.requireSigning]).
/// - **The issuer and audience**, `jwtIssuer` (`tom` when unset) and
///   `jwtAudience` (none when unset): written into every token and required of
///   every token verified.
/// - **The payload-encryption pair**, `jwtRsaPrivKey` / `jwtRsaPubKey`.
///
/// ## The refusal
///
/// Key material left unset falls back to the development keys of this user
/// and machine (tom_crypto's `TomDevelopmentKeys`, generated on first use into
/// `~/.tom/dev_keys/`, owner-only) — the RSA pair for RS256, the HS256 secret
/// for HS256 — so the result holds a development key and is `isDummy`. No key
/// is committed: every machine has its own, while the servers of one machine
/// share them, so an auth server and an application server agree. In a
/// development or test environment, or in development mode ([TomDevMode]),
/// that is a warning; anywhere else it is a [TomSigningKeyException] naming
/// the unset fields, raised before any development key is read or generated,
/// and nothing is installed. ES256 and EdDSA have no development key, so an
/// unconfigured ES256 or EdDSA server is refused in every environment.
///
/// ## Where this belongs in a boot
///
/// After the configuration is constructed and the runtime environment is
/// selected — it reads both — and before anything mints or verifies a token.
///
/// ```dart
/// TomRuntime.setCurrentEnvironment(Platform.environment['env'], 'prod');
/// final configuration = MyServerConfiguration(args);
/// installJwtSigning(configuration);
/// TomServer(configuration).start();
/// ```
///
/// Two servers that must trust each other's tokens — an auth server that issues
/// and an application server that verifies — agree on the issuer and audience;
/// the application server lists the auth server's public key in
/// `jwtVerificationKeyFiles` (or, with HS256, shares `jwtSharedSecretKey`).
TomJwtConfiguration installJwtSigning(
  TomBaseServerConfiguration configuration,
) {
  final algorithm = TomJwtAlgorithm.parse(
    _configured(configuration.jwtAlgorithm) ?? 'RS256',
  );
  final privPem = _configured(configuration.jwtRsaPrivKey);
  final pubPem = _configured(configuration.jwtRsaPubKey);
  final secret = _configured(configuration.jwtSharedSecretKey);
  final signingFile = _configured(configuration.jwtSigningKeyFile);
  final retiredFiles = [
    for (final path
        in (_configured(configuration.jwtVerificationKeyFiles) ?? '')
            .split(',')
            .map((p) => p.trim())
            .where((p) => p.isNotEmpty))
      path,
  ];

  // What would fall back, decided before any development key is read: a
  // server that is refused must not generate keys on its way out.
  final unconfigured = <String>[
    if (algorithm == TomJwtAlgorithm.hs256 && secret == null)
      'jwtSharedSecretKey',
    if (algorithm != TomJwtAlgorithm.hs256 &&
        signingFile == null &&
        retiredFiles.isEmpty)
      'jwtSigningKeyFile',
    if (privPem == null) 'jwtRsaPrivKey',
    if (pubPem == null) 'jwtRsaPubKey',
  ];
  if (unconfigured.contains('jwtSigningKeyFile') &&
      algorithm != TomJwtAlgorithm.rs256) {
    // No EC or Ed25519 development key is generated, so there is nothing to
    // fall back to.
    throw TomSigningKeyException(unconfigured);
  }
  if (unconfigured.isNotEmpty) {
    if (!isDevelopmentOrTestRuntime()) {
      throw TomSigningKeyException(unconfigured);
    }
    tomLog.warn(
      'JWT signing falls back to the development keys of this machine '
      '(${TomDevelopmentKeys.directory ?? '~/.tom/dev_keys'}) for '
      '${unconfigured.join(', ')}. They are generated per user and machine; '
      'this is permitted here only because the runtime environment is a '
      'development or test one or development mode (TOM_DEV_MODE) is on.',
    );
  }

  jwt.JWTKey signingKey;
  String? signingKeyId;
  var canSign = true;
  final keys = <TomJwtKey>[];

  if (algorithm == TomJwtAlgorithm.hs256) {
    final key = secret == null
        ? TomDevelopmentKeys.current.hmacKey
        : jwt.SecretKey(secret);
    signingKey = key;
    keys.add(TomJwtKey.hmac(key));
  } else {
    final retired = [
      for (final path in retiredFiles)
        TomJwtKey.publicPem(
          readPemFile(path, algorithm),
          algorithm,
          source: path,
        ),
    ];
    TomJwtSigningKey? signing;
    if (signingFile != null) {
      signing = TomJwtSigningKey.privatePem(
        readPemFile(signingFile, algorithm),
        algorithm,
        source: signingFile,
      );
    } else if (retired.isEmpty) {
      signing = TomJwtSigningKey.rsa(
        jwt.RSAPrivateKey.raw(TomDevelopmentKeys.current.rsaPrivateKey),
      );
    }
    if (signing != null) {
      signingKey = signing.signingKey;
      signingKeyId = signing.keyId;
      keys.add(signing.publicKey);
    } else {
      // Verify-only: nothing here may sign. A random secret under an
      // asymmetric algorithm makes any attempt fail loudly rather than mint a
      // token with a key somebody else holds.
      canSign = false;
      signingKey = jwt.SecretKey(
        base64Url.encode(List.generate(32, (_) => _random.nextInt(256))),
      );
    }
    for (final key in retired) {
      if (!keys.any((k) => k.keyId == key.keyId)) keys.add(key);
    }
  }

  final installed = TomJwtConfiguration(
    signingKey,
    algorithm.algorithm,
    privPem == null
        ? TomDevelopmentKeys.current.rsaPrivateKey
        : RsaKeyHelper.parsePrivateKeyFromPem(privPem),
    pubPem == null
        ? TomDevelopmentKeys.current.rsaPublicKey
        : RsaKeyHelper.parsePublicKeyFromPem(pubPem),
  )..keyId = signingKeyId;
  TomJwtConfiguration.defaultSignConfiguration = installed;
  TomJwtSigning.install(
    TomJwtSigning(
      algorithm: algorithm,
      keys: keys,
      signingKeyId: signingKeyId,
      canSign: canSign,
      issuer:
          _configured(configuration.jwtIssuer) ?? TomJwtSigning.defaultIssuer,
      audience: _configured(configuration.jwtAudience),
    ),
  );
  return installed;
}

final Random _random = Random.secure();

/// Why the payload of [token] fails the issuer and audience checks
/// `JWT.verify` makes, in its words; `null` when it passes. For a token whose
/// signature a native signer verified.
String? _claimsRefusal(String token, String issuer, String? audience) {
  final payload = jwt.JWT.decode(token).payload;
  if (payload is! Map) return 'invalid payload';
  if (payload['iss'] != issuer) return 'invalid issuer';
  if (audience != null) {
    final aud = payload['aud'];
    final matches = aud is String
        ? aud == audience
        : aud is List && aud.contains(audience);
    if (!matches) return 'invalid audience';
  }
  return null;
}

/// Whether [token]'s ES256 signature holds under [key] (a
/// `dart_jsonwebtoken` EC public key), checked by tom_crypto's [TomEcdsa]:
/// the signature must be exactly `r || s` of 32 bytes each.
bool _verifyEs256(String token, jwt.JWTKey key) {
  final parts = token.split('.');
  if (parts.length != 3 || key is! jwt.ECPublicKey) return false;
  final q = key.key.Q;
  final x = q?.x?.toBigInteger();
  final y = q?.y?.toBigInteger();
  if (x == null || y == null) return false;
  final Uint8List signature;
  try {
    signature = base64Url.decode(base64Url.normalize(parts[2]));
  } on FormatException {
    return false;
  }
  return TomEcdsa.verifyRaw(
    TomEcPublicKey.fromCoordinates(TomEcCurve.p256, x, y),
    Uint8List.fromList(ascii.encode('${parts[0]}.${parts[1]}')),
    signature,
  );
}

/// The `iss` claim of [token], unverified, or `null`: it only chooses whose
/// keys verify the token.
String? _issuerClaimOf(String token) {
  try {
    final payload = jwt.JWT.decode(token).payload;
    final issuer = payload is Map ? payload['iss'] : null;
    return issuer is String ? issuer : null;
  } on Object {
    return null;
  }
}

/// The decoded header of [token]; throws a [FormatException] when it has
/// none that decodes to a JSON object.
Map<String, Object?> _headerOf(String token) {
  final encoded = token.split('.').first;
  final padded = encoded.padRight((encoded.length + 3) ~/ 4 * 4, '=');
  final decoded = jsonDecode(utf8.decode(base64Url.decode(padded)));
  if (decoded is! Map<String, Object?>) {
    // throws-outside-family: parse contract — the caller treats any decoding
    // failure of a presented token alike, as a token this deployment did not
    // issue, and logs only its first line.
    throw const FormatException('the token header is not a JSON object');
  }
  return decoded;
}

/// [error]'s reason, with the part that may quote the token it failed on cut
/// off.
///
/// `dart_jsonwebtoken` raises fixed strings for everything it anticipates
/// (`invalid signature`, `not a jwt`, `invalid header`), and wraps everything
/// else in a `JWTUndefinedException` whose message is the underlying
/// exception's `toString()`. That one path is the leak: a `FormatException`
/// from the base64 decoder prints the input it choked on, so interpolating the
/// message whole writes a slice of the presented credential into the log — and
/// a token this deployment cannot read is very often a live credential
/// somewhere else.
///
/// A `FormatException` puts its own text first and the quoted source on the
/// lines after it, so the first line is the reason and nothing but. That is the
/// rule here, and `test/server_test.dart` holds the battery that falsifies it:
/// a set of malformed tokens, and the requirement that no line the module
/// writes contains any of them.
String _reasonWithoutTheToken(Object error) {
  final text = error is jwt.JWTException ? error.message : error.toString();
  final firstLine = text.split('\n').first.trim();
  return firstLine.isEmpty ? error.runtimeType.toString() : firstLine;
}

/// Verifies [token]'s signature against the installed signing configuration and
/// returns it decoded, or `null` when it is not a token this deployment issued.
///
/// ## Why this exists at all
///
/// [TomClientJwtToken] *decodes*: it splits the token, base64-decodes the
/// payload and decrypts the `encrypted` section, and at no point consults the
/// signature. That is right for the client half, which holds no verifying key
/// and has nothing to gain from lying to itself. It is wrong for the inbound
/// server path, where the payload is whatever the caller last wrote in it —
/// and everything the request is then judged by, the [TomPrincipal] included,
/// is reconstructed from that payload.
///
/// The signature is the only thing that distinguishes a token this server
/// minted from a token a client typed. This function is where that is checked,
/// and [extractAuthentication] is the one call site that matters.
///
/// ## Why here and not in the value class
///
/// Verifying inside [TomClientJwtToken]'s constructor would be the tighter
/// guarantee — no code path could hold an unverified token — but the same class
/// runs in Flutter clients that have no verifying key, so it would need an
/// opt-out, and an opt-out is the hole again with a flag in front of it. The
/// check therefore lives on the server, next to the configuration that installs
/// the key it checks against.
///
/// ## What is checked
///
/// **Whose token it is**, against [TomJwtSigning.current]:
///
/// - the `alg` header must be this deployment's algorithm — never taken from
///   the token, which could otherwise ask for an RS256 public key to be
///   checked as an HMAC secret;
/// - the `kid` header must name a key this deployment holds — the signing key
///   or a retired key still verifying (HS256 has one key and no ids);
/// - the signature must verify against that key;
/// - `iss` must be the configured issuer, and `aud` the configured audience
///   when one is configured.
///
/// **A tenant's token** — one whose `iss` is the issuer of a tenant of the
/// installed [TomTenantIssuers] — is held to that tenant instead: its `kid`
/// must name one of the tenant's keys as last read
/// ([TomTenantIssuers.prepare]), its `alg` that key's algorithm, `iss` and
/// `aud` the tenant's, and its `tenant` claim must name the tenant. Another
/// tenant's key, or the deployment's, verifies none of its tokens.
///
/// **A session-only key** ([TomSessionSigningKeys]) verifies the tokens it
/// signed, under the issuer and audience of the deployment or tenant whose
/// tokens they are, for as long as it lives.
///
/// That is what makes an auth server and an application server configured
/// with one key pair trust each other's tokens, through a rotation, and
/// nobody else's.
///
/// The validity window is deliberately *not* checked here, and that is a
/// decision rather than an omission. An expired token still has to reach the
/// request zone: it is the only thing left identifying who is asking, and a
/// refresh or re-login endpoint is reached with exactly it. The framework
/// already answers expiry one layer up — `tomDefaultAuthenticationMiddleware`
/// resolves an expired session to *no principal*, so the request is served as
/// anonymous while the credentials survive for the endpoint that can renew
/// them. Rejecting `exp` here would drop the token as well and break the
/// renewal path, which is the one thing an expired session still needs.
///
/// The two questions are genuinely different: these checks ask *is this ours*
/// and the window asks *is it still current*. Only the first can be forged, and
/// only the first is this function's business.
///
/// ## What a failure produces
///
/// `null`, and a warning naming the reason. Not an exception: the caller's
/// contract is that a token it cannot use means *no credentials*, so a forged
/// token buys anonymous access rather than the claims it forged, and
/// authorization is decided downstream exactly as it is for a request that
/// presented nothing. Throwing would turn a hostile request into a 500 and hand
/// the sender a way to tell a rejected signature from an accepted one.
///
/// The warning matters more than it looks: a bad signature on a live server is
/// either a misconfigured pair of deployments or somebody probing, and both are
/// things an operator wants to see. It is a warning rather than an error
/// because a caller can produce it at will.
///
/// The warning never contains the token. See [_reasonWithoutTheToken] for the
/// one path that would otherwise put it there.
TomClientJwtToken? verifyBearerToken(String token, {bool decrypt = true}) {
  try {
    final header = _headerOf(token);
    final alg = header['alg'];
    final kidClaim = header['kid'];
    final kid = kidClaim is String ? kidClaim : null;
    final issuers = TomTenantIssuers.current;
    final claimedIssuer = issuers == null ? null : _issuerClaimOf(token);
    final tenant = claimedIssuer == null
        ? null
        : issuers!.tenantOf(claimedIssuer);
    final TomJwtKey key;
    final String issuer;
    final String? audience;
    if (tenant != null) {
      // A tenant's token: its keys alone, its issuer and audience.
      final found = kid == null
          ? null
          : issuers!.cachedKey(tenant, kid) ??
                TomSessionSigningKeys.current.keyFor(kid);
      if (found == null) {
        tomLog.warn(
          'Rejected a bearer token of tenant $tenant signed with a key it '
          'does not hold (kid: ${kid ?? 'none'})',
        );
        return null;
      }
      key = found;
      issuer = claimedIssuer!;
      audience = issuers!.audienceFor(tenant);
    } else {
      final signing = TomJwtSigning.current;
      final session = kid == null
          ? null
          : TomSessionSigningKeys.current.keyFor(kid);
      // The algorithm is the key's, never the token's: a verifier that took
      // `alg` from the header could be told to check an RS256 public key as
      // an HMAC secret, and anyone can compute that HMAC.
      if (session == null && alg != signing.algorithm.jwtName) {
        tomLog.warn(
          'Rejected a bearer token signed with $alg; this deployment signs '
          'with ${signing.algorithm.jwtName}',
        );
        return null;
      }
      final found = session ?? signing.keyFor(kid);
      if (found == null) {
        tomLog.warn(
          'Rejected a bearer token signed with a key this deployment does not '
          'hold (kid: ${kid ?? 'none'})',
        );
        return null;
      }
      key = found;
      issuer = signing.issuer;
      audience = signing.audience;
    }
    if (alg != key.algorithm.jwtName) {
      tomLog.warn(
        'Rejected a bearer token signed with $alg under a '
        '${key.algorithm.jwtName} key',
      );
      return null;
    }
    // A native signer installed (tom_core_native_crypto) verifies RS256 and
    // ES256 signatures; without one, ES256 is verified by tom_crypto's
    // TomEcdsa (the signature exactly r || s, the key's point on P-256). The
    // claims are then checked here exactly as dart_jsonwebtoken checks them.
    // For RS256 without a native signer, HS256 and EdDSA, dart_jsonwebtoken
    // verifies everything in Dart.
    final native =
        TomJws.verifySignature(
          token,
          key.verificationKey,
          key.algorithm.algorithm,
        ) ??
        (key.algorithm == TomJwtAlgorithm.es256
            ? _verifyEs256(token, key.verificationKey)
            : null);
    if (native == null) {
      jwt.JWT.verify(
        token,
        key.verificationKey,
        // See "What is checked": the window belongs to the layer that can act
        // on it, and dropping an expired token here would take the
        // credentials a renewal endpoint needs with it.
        checkExpiresIn: false,
        checkNotBefore: false,
        issuer: issuer,
        audience: audience == null ? null : jwt.Audience.one(audience),
      );
    } else {
      final refused = native
          ? _claimsRefusal(token, issuer, audience)
          : 'invalid signature';
      if (refused != null) {
        tomLog.warn('Rejected a bearer token: $refused');
        return null;
      }
    }
    if (tenant != null) {
      // A tenant's issuer vouches for its own tenant only.
      final payload = jwt.JWT.decode(token).payload;
      final named = payload is Map ? payload['tenant'] : null;
      if (named != tenant) {
        tomLog.warn(
          'Rejected a bearer token of tenant $tenant\'s issuer naming '
          'another tenant',
        );
        return null;
      }
    }
  } on jwt.JWTException catch (e) {
    tomLog.warn('Rejected a bearer token: ${_reasonWithoutTheToken(e)}');
    return null;
  } on Object catch (e) {
    // Anything else the decoder objects to — a malformed token, a payload that
    // is not JSON — is the same answer to the caller: this is not a token this
    // server issued. Reported separately because an unexpected type here means
    // the library changed under us, and a silent `null` would hide that.
    tomLog.warn(
      'Rejected an unreadable bearer token: ${_reasonWithoutTheToken(e)}',
    );
    return null;
  }
  try {
    return TomClientJwtToken(token, decrypt: decrypt);
  } on Object catch (e) {
    // A verified signature and an undecryptable body is a genuine oddity: the
    // token is ours, so this is a key rotation caught mid-flight or a corrupted
    // `encrypted` section rather than a forgery.
    tomLog.warn(
      'Rejected a signed bearer token that would not decode: '
      '${_reasonWithoutTheToken(e)}',
    );
    return null;
  }
}
