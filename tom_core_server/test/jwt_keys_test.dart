/// Asymmetric token signing, key rotation, and the published key set.
///
/// The key files under `test/fixtures/jwt/` were generated with openssl for
/// this suite: two RSA keys (a rotation needs two), one P-256 key and one
/// Ed25519 key. They sign
/// nothing outside these tests.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:jose/jose.dart' as jose;
import 'package:shelf/shelf.dart' show Request;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

const _dir = 'test/fixtures/jwt';
String _file(String name) => '$_dir/$name';
String _pem(String name) => File(_file(name)).readAsStringSync();

class _JwtConfig extends TomBaseServerConfiguration {
  _JwtConfig() : super([]);
  @override
  void setValues(Map<String, Object?> values) {}
}

/// Mints a token for alice under whatever [installJwtSigning] installed.
String _mint({String? audience}) {
  final signing = TomJwtSigning.current;
  return TomServerJwtToken({
    'username': 'alice',
  }, audience: audience ?? signing.audience).getJWT(signing.issuer);
}

String? _kidOf(String token) => jwt.JWT.decode(token).header?['kid'] as String?;

void main() {
  // A development fallback generates keys: into a temporary folder, never
  // into the user's ~/.tom/dev_keys.
  TomTestKeys.useTemporaryDevelopmentKeys();
  TomJwtConfiguration? original;

  setUp(() {
    original = TomJwtConfiguration.installedSignConfiguration;
    TomRuntime.reset();
    TomRuntime.addEnvironment(
      const TomEnvironment('dev', isDevelopment: true, isTest: true),
    );
    TomRuntime.setCurrentEnvironment('dev', '');
  });

  tearDown(() {
    TomJwtConfiguration.installedSignConfiguration = original;
    TomJwtSigning.reset();
    TomRuntime.reset();
  });

  group('keys', () {
    test('a private key and its public half have the same id', () {
      for (final (name, algorithm) in [
        ('rsa_a', TomJwtAlgorithm.rs256),
        ('ec', TomJwtAlgorithm.es256),
        ('ed25519', TomJwtAlgorithm.eddsa),
      ]) {
        final signing = TomJwtSigningKey.privatePem(
          _pem('${name}_private.pem'),
          algorithm,
        );
        final public = TomJwtKey.publicPem(
          _pem('${name}_public.pem'),
          algorithm,
        );
        expect(signing.keyId, public.keyId, reason: name);
      }
    });

    test('different keys have different ids', () {
      final a = TomJwtKey.publicPem(
        _pem('rsa_a_public.pem'),
        TomJwtAlgorithm.rs256,
      );
      final b = TomJwtKey.publicPem(
        _pem('rsa_b_public.pem'),
        TomJwtAlgorithm.rs256,
      );
      expect(a.keyId, isNot(b.keyId));
    });

    test('the id is the RFC 7638 thumbprint of the required members', () {
      // Recomputed independently from the published JWK.
      final key = TomJwtKey.publicPem(
        _pem('rsa_a_public.pem'),
        TomJwtAlgorithm.rs256,
      );
      final jwk = key.jwk!;
      final canonical = '{"e":"${jwk['e']}","kty":"RSA","n":"${jwk['n']}"}';
      expect(
        key.keyId,
        TomJwtKey.thumbprint(jsonDecode(canonical) as Map<String, Object?>),
      );
      expect(key.keyId, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
    });

    test('a key of the wrong kind is refused, naming the file', () {
      expect(
        () => TomJwtKey.publicPem(
          _pem('ec_public.pem'),
          TomJwtAlgorithm.rs256,
          source: 'ec_public.pem',
        ),
        throwsA(
          isA<TomJwtKeyException>()
              .having((e) => e.key, 'key', 'jwt.keys.unreadable_key_file')
              .having(
                (e) => e.parameters?['source'],
                'source',
                'ec_public.pem',
              ),
        ),
      );
    });

    test('an unknown algorithm is refused', () {
      expect(
        () => TomJwtAlgorithm.parse('none'),
        throwsA(
          isA<TomJwtKeyException>().having(
            (e) => e.key,
            'key',
            'jwt.keys.unknown_algorithm',
          ),
        ),
      );
      expect(TomJwtAlgorithm.parse('es256'), TomJwtAlgorithm.es256);
      expect(TomJwtAlgorithm.parse('eddsa'), TomJwtAlgorithm.eddsa);
      expect(TomJwtAlgorithm.parse('EdDSA'), TomJwtAlgorithm.eddsa);
    });
  });

  group('selfTestJwtSigning', () {
    tearDown(() => TomJws.globalSettingSigner = null);

    test('ST-1: a signer that fails is refused with its reason', () {
      installJwtSigning(
        _JwtConfig()..jwtSigningKeyFile = _file('rsa_a_private.pem'),
      );
      TomJws.globalSettingSigner = _ScriptedSigner(
        sign: () => throw StateError('BAD_E_VALUE from the signer'),
      );
      expect(
        selfTestJwtSigning,
        throwsA(
          isA<TomSigningSelfTestException>()
              .having((e) => e.key, 'key', 'jwt.signing.self_test_failed')
              .having(
                (e) => e.defaultUserMessage,
                'message',
                allOf(
                  contains('RS256 signing (native)'),
                  contains('BAD_E_VALUE'),
                ),
              ),
        ),
      );
    });

    test('ST-2: a signature that does not verify is refused', () {
      installJwtSigning(
        _JwtConfig()..jwtSigningKeyFile = _file('rsa_a_private.pem'),
      );
      TomJws.globalSettingSigner = _ScriptedSigner(sign: () => Uint8List(256));
      expect(
        selfTestJwtSigning,
        throwsA(
          isA<TomSigningSelfTestException>().having(
            (e) => e.defaultUserMessage,
            'message',
            contains('does not verify'),
          ),
        ),
      );
    });

    test('ST-3: a verify-only server signs nothing', () {
      installJwtSigning(
        _JwtConfig()..jwtVerificationKeyFiles = _file('rsa_a_public.pem'),
      );
      expect(selfTestJwtSigning(), 'Token signing self-test: verify only.');
    });
  });

  group('signing from configured key files', () {
    test('RS256 signs with the file\'s key and names it', () {
      installJwtSigning(
        _JwtConfig()..jwtSigningKeyFile = _file('rsa_a_private.pem'),
      );
      final token = _mint();
      expect(_kidOf(token), TomJwtSigning.current.signingKeyId);
      expect(jwt.JWT.decode(token).header?['alg'], 'RS256');
      expect(verifyBearerToken(token), isNotNull);
    });

    test('ES256 signs and verifies', () {
      installJwtSigning(
        _JwtConfig()
          ..jwtAlgorithm = 'ES256'
          ..jwtSigningKeyFile = _file('ec_private.pem'),
      );
      final token = _mint();
      expect(jwt.JWT.decode(token).header?['alg'], 'ES256');
      expect(verifyBearerToken(token), isNotNull);
    });

    test('ES256 is verified by TomEcdsa: a changed payload, a signature of '
        'another length and a DER signature are refused', () {
      installJwtSigning(
        _JwtConfig()
          ..jwtAlgorithm = 'ES256'
          ..jwtSigningKeyFile = _file('ec_private.pem'),
      );
      final parts = _mint().split('.');
      final forged =
          '${parts[0]}.${base64Url.encode(utf8.encode('{"username":"mallory"}')).replaceAll('=', '')}.${parts[2]}';
      expect(verifyBearerToken(forged), isNull);
      final raw = base64Url.decode(base64Url.normalize(parts[2]));
      String withSignature(List<int> signature) =>
          '${parts[0]}.${parts[1]}.${base64Url.encode(signature).replaceAll('=', '')}';
      expect(verifyBearerToken(withSignature([0, ...raw])), isNull);
      final der = TomEcdsa.encodeDerSignature(
        BigInt.parse(_hex(raw.sublist(0, 32)), radix: 16),
        BigInt.parse(_hex(raw.sublist(32)), radix: 16),
      );
      expect(verifyBearerToken(withSignature(der)), isNull);
      expect(verifyBearerToken(withSignature(raw)), isNotNull);
    });

    test('an OpenSSL 3 key file: its public half carries e = 65537 and its '
        'tokens verify', () {
      // A key whose private exponent is reduced modulo lambda(n), for which
      // pointycastle's own publicExponent is wrong.
      installJwtSigning(
        _JwtConfig()
          ..jwtSigningKeyFile = _file('rsa_openssl3_lambda_private.pem'),
      );
      final jwk = TomJwtSigning.current.keys.first.jwk!;
      final published = RsaKeyHelper.parsePublicKeyFromPem(
        File(_file('rsa_openssl3_lambda_public.pem')).readAsStringSync(),
      );
      expect(
        jwk['e'],
        base64Url.encode(_unsigned(published.exponent!)).replaceAll('=', ''),
      );
      expect(verifyBearerToken(_mint()), isNotNull);
      expect(
        selfTestJwtSigning(),
        'Token signing self-test passed: RS256, '
        'pure Dart.',
      );
    });

    test('EdDSA signs and verifies; a changed token is refused', () {
      installJwtSigning(
        _JwtConfig()
          ..jwtAlgorithm = 'EdDSA'
          ..jwtSigningKeyFile = _file('ed25519_private.pem'),
      );
      final token = _mint();
      final header = jwt.JWT.decode(token).header!;
      expect(header['alg'], 'EdDSA');
      expect(header['kid'], TomJwtSigning.current.signingKeyId);
      expect(verifyBearerToken(token)?.payload?['username'], 'alice');
      final parts = token.split('.');
      final forged =
          '${parts[0]}.${base64Url.encode(utf8.encode('{"username":"mallory"}')).replaceAll('=', '')}.${parts[2]}';
      expect(verifyBearerToken(forged), isNull);
    });

    test('an EdDSA key verifies with only its public half', () {
      installJwtSigning(
        _JwtConfig()
          ..jwtAlgorithm = 'EdDSA'
          ..jwtSigningKeyFile = _file('ed25519_private.pem'),
      );
      final token = _mint();
      installJwtSigning(
        _JwtConfig()
          ..jwtAlgorithm = 'EdDSA'
          ..jwtVerificationKeyFiles = _file('ed25519_public.pem'),
      );
      expect(TomJwtSigning.current.canSign, isFalse);
      expect(verifyBearerToken(token), isNotNull);
    });

    test('EdDSA with no key file is refused even in development', () {
      expect(
        () => installJwtSigning(_JwtConfig()..jwtAlgorithm = 'EdDSA'),
        throwsA(isA<TomSigningKeyException>()),
      );
    });

    test('ES256 with no key file is refused even in development', () {
      expect(
        () => installJwtSigning(_JwtConfig()..jwtAlgorithm = 'ES256'),
        throwsA(isA<TomSigningKeyException>()),
      );
    });

    test('a key file that does not exist is refused, naming it', () {
      expect(
        () => installJwtSigning(
          _JwtConfig()..jwtSigningKeyFile = _file('missing.pem'),
        ),
        throwsA(
          isA<TomJwtKeyException>().having(
            (e) => e.key,
            'key',
            'jwt.keys.unreadable_key_file',
          ),
        ),
      );
    });

    test('a server with configured keys boots outside development', () {
      TomRuntime.reset();
      TomRuntime.addEnvironment(const TomEnvironment('prod'));
      TomRuntime.setCurrentEnvironment('prod', '');
      final installed = installJwtSigning(
        _JwtConfig()
          ..jwtSigningKeyFile = _file('rsa_a_private.pem')
          ..jwtRsaPrivKey = _pem('rsa_b_private.pem')
          ..jwtRsaPubKey = _pem('rsa_b_public.pem'),
      );
      expect(installed.isDummy, isFalse);
    });
  });

  group('rotating the signing key', () {
    void installA() => installJwtSigning(
      _JwtConfig()..jwtSigningKeyFile = _file('rsa_a_private.pem'),
    );
    void installBKeepingA() => installJwtSigning(
      _JwtConfig()
        ..jwtSigningKeyFile = _file('rsa_b_private.pem')
        ..jwtVerificationKeyFiles = _file('rsa_a_public.pem'),
    );
    void installBOnly() => installJwtSigning(
      _JwtConfig()..jwtSigningKeyFile = _file('rsa_b_private.pem'),
    );

    test('a token signed before the rotation keeps verifying', () {
      installA();
      final before = _mint();
      installBKeepingA();
      final after = _mint();

      expect(_kidOf(after), isNot(_kidOf(before)), reason: 'B signs now');
      expect(verifyBearerToken(before), isNotNull);
      expect(verifyBearerToken(after), isNotNull);
    });

    test('once the old key is removed, its tokens stop verifying', () {
      installA();
      final before = _mint();
      installBOnly();
      expect(verifyBearerToken(before), isNull);
      expect(verifyBearerToken(_mint()), isNotNull);
    });

    test('both keys are published during the rotation', () {
      installBKeepingA();
      final kids = [
        for (final key
            in (TomJwtSigning.current.jwks!['keys'] as List).cast<Map>())
          key['kid'],
      ];
      expect(kids, hasLength(2));
      expect(kids.first, TomJwtSigning.current.signingKeyId);
    });
  });

  group('what a verifier refuses', () {
    test('a token naming another algorithm — the HS256 confusion attack', () {
      // The classic forgery: sign with HS256 using the *public* key as the
      // HMAC secret. A verifier that took `alg` from the token would check it
      // with the public key it holds — and the MAC would match.
      installJwtSigning(
        _JwtConfig()..jwtSigningKeyFile = _file('rsa_a_private.pem'),
      );
      final forged = jwt
          .JWT(
            {'username': 'mallory'},
            issuer: TomJwtSigning.current.issuer,
            header: {'kid': TomJwtSigning.current.signingKeyId},
          )
          .sign(
            jwt.SecretKey(_pem('rsa_a_public.pem')),
            algorithm: jwt.JWTAlgorithm.HS256,
          );
      expect(verifyBearerToken(forged), isNull);
    });

    test('a token naming no key, or a key not held', () {
      installJwtSigning(
        _JwtConfig()..jwtSigningKeyFile = _file('rsa_a_private.pem'),
      );
      final unnamed = jwt
          .JWT({'username': 'alice'}, issuer: 'tom')
          .sign(
            jwt.RSAPrivateKey(_pem('rsa_a_private.pem')),
            algorithm: jwt.JWTAlgorithm.RS256,
          );
      expect(verifyBearerToken(unnamed), isNull);
    });

    test('a token from another issuer', () {
      installJwtSigning(
        _JwtConfig()..jwtSigningKeyFile = _file('rsa_a_private.pem'),
      );
      final other = TomServerJwtToken({
        'username': 'alice',
      }).getJWT('someone-else');
      expect(verifyBearerToken(other), isNull);
    });

    test(
      'a token for another audience, or for none, when one is configured',
      () {
        installJwtSigning(
          _JwtConfig()
            ..jwtSigningKeyFile = _file('rsa_a_private.pem')
            ..jwtIssuer = 'auth.example'
            ..jwtAudience = 'orders-api',
        );
        expect(verifyBearerToken(_mint()), isNotNull);
        expect(verifyBearerToken(_mint(audience: 'billing-api')), isNull);
        final none = TomServerJwtToken({
          'username': 'alice',
        }).getJWT('auth.example');
        expect(verifyBearerToken(none), isNull);
      },
    );
  });

  group('a verify-only server', () {
    test('verifies the issuer\'s tokens and refuses to issue', () {
      installJwtSigning(
        _JwtConfig()..jwtSigningKeyFile = _file('rsa_a_private.pem'),
      );
      final issued = _mint();

      installJwtSigning(
        _JwtConfig()..jwtVerificationKeyFiles = _file('rsa_a_public.pem'),
      );
      expect(TomJwtSigning.current.canSign, isFalse);
      expect(verifyBearerToken(issued), isNotNull);
      expect(
        TomJwtSigning.current.requireSigning,
        throwsA(
          isA<TomJwtKeyException>().having(
            (e) => e.key,
            'key',
            'jwt.keys.verify_only',
          ),
        ),
      );
    });
  });

  group('the JSON Web Key Set', () {
    test('publishes the public keys with their ids', () async {
      installJwtSigning(
        _JwtConfig()..jwtSigningKeyFile = _file('rsa_a_private.pem'),
      );
      final response = await TomJwksServer().jwks();
      expect(response.statusCode, 200);
      expect(response.headers['content-type'], 'application/jwk-set+json');
      expect(response.headers['cache-control'], contains('max-age=300'));
      final set = jsonDecode(await response.readAsString()) as Map;
      final key = (set['keys'] as List).single as Map;
      expect(key['kty'], 'RSA');
      expect(key['alg'], 'RS256');
      expect(key['use'], 'sig');
      expect(key['kid'], TomJwtSigning.current.signingKeyId);
      expect(key.containsKey('d'), isFalse, reason: 'never the private part');
    });

    test('an EdDSA deployment publishes its OKP key', () async {
      installJwtSigning(
        _JwtConfig()
          ..jwtAlgorithm = 'EdDSA'
          ..jwtSigningKeyFile = _file('ed25519_private.pem'),
      );
      final set =
          jsonDecode(await (await TomJwksServer().jwks()).readAsString())
              as Map;
      final key = (set['keys'] as List).single as Map;
      expect(key['kty'], 'OKP');
      expect(key['crv'], 'Ed25519');
      expect(key['alg'], 'EdDSA');
      expect(key['x'], isA<String>());
      expect(key.containsKey('d'), isFalse, reason: 'never the private part');
      expect(
        key['kid'],
        TomJwtKey.thumbprint({'crv': 'Ed25519', 'kty': 'OKP', 'x': key['x']}),
        reason: 'the RFC 7638 thumbprint of an OKP key',
      );
      expect(key['kid'], TomJwtSigning.current.signingKeyId);

      // The published key alone verifies a token's signature, as RFC 8037
      // defines it: Ed25519 over the token's signing input. (package:jose,
      // which the next test uses, reads no OKP keys.)
      final parts = _mint().split('.');
      expect(
        await TomSignatures.verify(
          TomSignatures.ed25519,
          base64Url.decode(base64Url.normalize(key['x'] as String)),
          Uint8List.fromList(utf8.encode('${parts[0]}.${parts[1]}')),
          base64Url.decode(base64Url.normalize(parts[2])),
        ),
        isTrue,
      );
    });

    test('an HS256 deployment publishes nothing', () async {
      installJwtSigning(_JwtConfig()..jwtAlgorithm = 'HS256');
      expect((await TomJwksServer().jwks()).statusCode, 404);
    });

    test(
      'a third-party library verifies tokens through the published set',
      () async {
        // `package:jose` shares no code with the framework: it fetches the set
        // over HTTP, picks the key by `kid` and checks the signature itself.
        for (final (algorithm, file) in [
          ('RS256', 'rsa_a_private.pem'),
          ('ES256', 'ec_private.pem'),
        ]) {
          installJwtSigning(
            _JwtConfig()
              ..jwtAlgorithm = algorithm
              ..jwtSigningKeyFile = _file(file),
          );
          final server = await shelf_io.serve(
            (Request _) => TomJwksServer().jwks(),
            InternetAddress.loopbackIPv4,
            0,
          );
          try {
            final store = jose.JsonWebKeyStore()
              ..addKeySetUrl(
                Uri.parse(
                  'http://127.0.0.1:${server.port}/.well-known/jwks.json',
                ),
              );
            // The set is served from loopback over plain HTTP, which the
            // default loader refuses; production key sets are https.
            final verified = await jose.JsonWebKeySetLoader.runZoned(
              () => jose.JsonWebToken.decodeAndVerify(_mint(), store),
              loader: jose.DefaultJsonWebKeySetLoader(allowHttp: true),
            );
            expect(verified.claims['username'], 'alice', reason: algorithm);
          } finally {
            await server.close(force: true);
          }
        }
      },
    );
  });
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

List<int> _unsigned(BigInt value) {
  var hex = value.toRadixString(16);
  if (hex.length.isOdd) hex = '0$hex';
  return [
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ];
}

/// A JWS signer whose signature [_signature] scripts; it verifies nothing
/// itself, so Dart verifies.
class _ScriptedSigner implements TomJwsSigner {
  _ScriptedSigner({required Uint8List Function() sign}) : _signature = sign;

  final Uint8List Function() _signature;

  @override
  Uint8List? sign(String algorithm, jwt.JWTKey key, Uint8List body) =>
      _signature();

  @override
  bool? verify(
    String algorithm,
    jwt.JWTKey key,
    Uint8List body,
    Uint8List signature,
  ) => null;
}
