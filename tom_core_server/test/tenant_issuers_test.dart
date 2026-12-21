/// Tenant issuers without a database: how an issuer names its tenant, and
/// the session-only signing keys.
library;

import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/jwt_test_keys.dart';
import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/scripted_datasource.dart';

TomTenantIssuers _issuers({Map<String, String> segments = const {}}) =>
    TomTenantIssuers.template(
      keys: TomTenantKeys(
        TomTenantSigningKeyRepository(),
        compromised: TomMemoryCompromisedKeys(),
      ),
      issuerTemplate: 'https://id.example.test/t/{tenant}/oidc',
      audienceTemplate: 'api:{tenant}',
      segments: segments,
    );

void main() {
  setUpAll(() {
    initializeReflection();
    installTestJwtConfiguration();
    // The repository names its data source; nothing here reads from it.
    TomDataSourceInfo.datasources['main'] = ScriptedDataSourceInfo(
      ScriptedDataSource(),
    );
  });

  tearDownAll(() => TomDataSourceInfo.datasources.remove('main'));

  group('TomTenantIssuers.template', () {
    test('the issuer and audience carry the tenant\'s segment', () {
      final issuers = _issuers(segments: {'acme': 'acme-gmbh'});
      expect(
        issuers.issuerFor('acme'),
        'https://id.example.test/t/acme-gmbh/oidc',
      );
      expect(
        issuers.issuerFor('globex'),
        'https://id.example.test/t/globex/oidc',
      );
      expect(issuers.audienceFor('acme'), 'api:acme-gmbh');
    });

    test('an issuer names its tenant; anything else names none', () {
      final issuers = _issuers(segments: {'acme': 'acme-gmbh'});
      expect(
        issuers.tenantOf('https://id.example.test/t/acme-gmbh/oidc'),
        'acme',
      );
      expect(
        issuers.tenantOf('https://id.example.test/t/globex/oidc'),
        'globex',
      );
      for (final issuer in [
        'tom',
        'https://id.example.test/t/acme/oidc', // acme's segment is its slug
        'https://id.example.test/t//oidc',
        'https://id.example.test/t/a/b/oidc',
        'https://other.example.test/t/globex/oidc',
      ]) {
        expect(issuers.tenantOf(issuer), isNull, reason: issuer);
      }
    });

    test('a template without the placeholder is refused', () {
      expect(
        () => TomTenantIssuers.template(
          keys: TomTenantKeys(
            TomTenantSigningKeyRepository(),
            compromised: TomMemoryCompromisedKeys(),
          ),
          issuerTemplate: 'https://id.example.test',
        ),
        throwsArgumentError,
      );
    });

    test('without tenancy no segment publishes a key set', () async {
      final response = await TomTenantJwksServer.responseFor(
        _issuers(),
        'globex',
      );
      expect(response.statusCode, 404);
      expect(
        (await TomTenantJwksServer.responseFor(null, 'globex')).statusCode,
        404,
      );
    });
  });

  group('TomSessionSigningKeys', () {
    final keys = TomSessionSigningKeys.current;
    tearDown(keys.clear);

    String signed(TomSessionSigningKey key) => TomServerJwtToken(
      {'username': 'alice'},
      signingConfiguration: key.configuration,
    ).getJWT(TomJwtSigning.current.issuer);

    test('a session key signs tokens the deployment verifies', () {
      final key = keys.create('s1');
      final token = signed(key);
      expect(jwt.JWT.decode(token).header!['kid'], key.keyId);
      expect(jwt.JWT.decode(token).header!['alg'], 'EdDSA');
      expect(verifyBearerToken(token, decrypt: false), isNotNull);
    });

    test('a session key is in no key set the deployment publishes', () {
      final key = keys.create('s1', algorithm: TomJwtAlgorithm.es256);
      final published = TomJwtSigning.current.jwks?['keys'] as List? ?? [];
      expect([
        for (final k in published) (k as Map)['kid'],
      ], isNot(contains(key.keyId)));
    });

    test('an ended or expired key verifies nothing, and a new key ends the '
        'session\'s old one', () {
      final first = keys.create('s1');
      final firstToken = signed(first);
      final second = keys.create('s1');
      expect(keys.keyFor(first.keyId), isNull);
      expect(verifyBearerToken(firstToken, decrypt: false), isNull);
      expect(keys.keyFor(second.keyId), isNotNull);
      keys.end('s1');
      expect(keys.keyFor(second.keyId), isNull);
      final gone = keys.create('s2', lifetime: Duration.zero);
      expect(keys.keyFor(gone.keyId), isNull);
    });

    test('a token naming a session key is held to that key\'s algorithm', () {
      final key = keys.create('s1');
      final token = signed(key);
      final parts = token.split('.');
      final header = jwt.JWT.decode(token).header!..['alg'] = 'HS256';
      final forged = [
        base64Url.encode(utf8.encode(jsonEncode(header))).replaceAll('=', ''),
        parts[1],
        parts[2],
      ].join('.');
      expect(verifyBearerToken(forged, decrypt: false), isNull);
    });
  });
}
