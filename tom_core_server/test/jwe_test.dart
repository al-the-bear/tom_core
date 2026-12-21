/// JWE and the applications' encryption keys: a token minted for an
/// application with a key is encrypted to it and opens with its private key.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:pointycastle/export.dart' as pc;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/jwt_test_keys.dart';

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

TomJwtSigningKey _key(String file) => TomJwtSigningKey.privatePem(
  File('test/fixtures/jwt/$file').readAsStringSync(),
  TomJwtAlgorithm.rs256,
);

pc.RSAPrivateKey _private(TomJwtSigningKey key) =>
    (key.signingKey as jwt.RSAPrivateKey).key;

pc.RSAPublicKey _public(TomJwtSigningKey key) =>
    TomJwe.publicKeyOfJwk(key.publicKey.jwk!);

/// A user service answering `alice` of the application she signs in to.
class _Alice implements TomAuthenticationService {
  @override
  Future<TomAuthenticationInfo> authenticateUser(
    TomAuthenticationData a,
  ) async => TomAuthenticationInfo(
    TomPrincipal(
      authenticated: true,
      application: a.application,
      user: TomUser(id: 'u1', username: a.username),
      aci: TomAccessControlInformation(roles: const ['user']),
    ),
    TomAccessControlDefinition(),
  );
}

TomAuthenticationMessage _login(String application) =>
    TomAuthenticationMessage()
      ..client = 'web'
      ..userName = 'alice'
      ..password = 's3cret'
      ..application = application
      ..process = 'login'
      ..clientLanguage = 'en'
      ..clientCountry = 'US'
      ..clientTimezone = 'UTC';

void main() {
  final app = _key('rsa_a_private.pem');
  final other = _key('rsa_b_private.pem');

  group('TomJwe', () {
    test('what is encrypted to a key opens with its private half alone', () {
      final compact = TomJwe.encrypt(
        'the signed token',
        _public(app),
        keyId: 'k1',
        contentType: 'JWT',
      );
      final parts = compact.split('.');
      expect(parts, hasLength(5));
      final header = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[0]))),
      );
      expect(header, {
        'alg': 'RSA-OAEP-256',
        'enc': 'A256GCM',
        'kid': 'k1',
        'cty': 'JWT',
      });
      expect(TomJwe.decrypt(compact, _private(app)), 'the signed token');
      expect(
        () => TomJwe.decrypt(compact, _private(other)),
        _throwsKey('jwe.undecryptable'),
      );
    });

    test('a changed part fails the integrity check', () {
      final parts = TomJwe.encrypt('payload', _public(app)).split('.');
      final tampered = [...parts]
        ..[3] = base64Url.encode(utf8.encode('different')).replaceAll('=', '');
      expect(
        () => TomJwe.decrypt(tampered.join('.'), _private(app)),
        _throwsKey('jwe.undecryptable'),
      );
      final otherHeader = [...parts]
        ..[0] = base64Url
            .encode(utf8.encode('{"alg":"RSA-OAEP-256","enc":"A256GCM","x":1}'))
            .replaceAll('=', '');
      expect(
        () => TomJwe.decrypt(otherHeader.join('.'), _private(app)),
        _throwsKey('jwe.undecryptable'),
        reason: 'the header is the authenticated data',
      );
    });

    test('other algorithms, malformed text and weak or foreign keys are '
        'refused', () {
      final parts = TomJwe.encrypt('payload', _public(app)).split('.');
      final rsa15 = [...parts]
        ..[0] = base64Url
            .encode(utf8.encode('{"alg":"RSA1_5","enc":"A256GCM"}'))
            .replaceAll('=', '');
      expect(
        () => TomJwe.decrypt(rsa15.join('.'), _private(app)),
        _throwsKey('jwe.unsupported_algorithm'),
      );
      expect(
        () => TomJwe.decrypt('a.b.c', _private(app)),
        _throwsKey('jwe.malformed'),
      );
      final weak = pc.RSAPublicKey(
        BigInt.parse('d' * 256, radix: 16),
        BigInt.from(65537),
      );
      expect(
        () => TomJwe.encrypt('payload', weak),
        _throwsKey('jwe.unsupported_key'),
      );
      expect(
        () => TomJwe.publicKeyOfJwk(const {'kty': 'EC', 'crv': 'P-256'}),
        _throwsKey('jwe.unsupported_key'),
      );
    });
  });

  group('TomApplicationEncryptionKeys', () {
    setUpAll(installTestJwtConfiguration);
    tearDown(TomApplicationEncryptionKeys.reset);

    test('a key is registered per application, replaced and removed', () async {
      final keys = TomMemoryApplicationEncryptionKeys();
      final registered = await keys.register('console', app.publicKey.jwk!);
      expect(registered.keyId, app.keyId, reason: 'its RFC 7638 thumbprint');
      expect((await keys.keyFor('console'))!.keyId, app.keyId);
      expect(await keys.keyFor('portal'), isNull);
      await keys.register('console', other.publicKey.jwk!);
      expect((await keys.keyFor('console'))!.keyId, other.keyId);
      await keys.remove('console');
      expect(await keys.keyFor('console'), isNull);
    });

    test('a token minted for an application with a key is encrypted to it '
        'and decrypts with its private key; others are not', () async {
      final saved =
          TomAuthenticationServer.globalSettingUserAuthenticationService;
      TomAuthenticationServer.globalSettingUserAuthenticationService = _Alice();
      addTearDown(
        () => TomAuthenticationServer.globalSettingUserAuthenticationService =
            saved,
      );
      final keys = TomMemoryApplicationEncryptionKeys();
      await keys.register('console', app.publicKey.jwk!);
      TomApplicationEncryptionKeys.install(keys);

      final console = await TomAuthenticationServer().authenticatePass1(
        _login('console'),
      );
      expect(console.error, isEmpty);
      final encrypted = console.authorizationToken;
      expect(encrypted.split('.'), hasLength(5));
      final header = jsonDecode(
        utf8.decode(
          base64Url.decode(base64Url.normalize(encrypted.split('.').first)),
        ),
      );
      expect(header['kid'], app.keyId);
      expect(header['cty'], 'JWT');
      expect(
        () => TomJwe.decrypt(encrypted, _private(other)),
        _throwsKey('jwe.undecryptable'),
      );
      final signed = TomJwe.decrypt(encrypted, _private(app));
      final verified = verifyBearerToken(signed)!;
      expect(verified.payload?['username'], 'alice');
      expect(verified.payload?['application'], 'console');
      expect(
        console.authenticationToken.split('.'),
        hasLength(3),
        reason: 'only the authorization token is encrypted',
      );

      final portal = await TomAuthenticationServer().authenticatePass1(
        _login('portal'),
      );
      expect(portal.authorizationToken.split('.'), hasLength(3));
      expect(verifyBearerToken(portal.authorizationToken), isNotNull);
    });
  });
}
