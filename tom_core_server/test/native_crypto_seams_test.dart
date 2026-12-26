/// The server's side of native cryptography: `verifyBearerToken` through an
/// installed `TomJwsSigner`, and the pepper keys read from the configuration.
///
/// The signer here computes in Dart and records its calls, so the suite needs
/// no native library; tom_core_native_crypto's own suite runs BoringSSL.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

const _dir = 'test/fixtures/jwt';
String _file(String name) => '$_dir/$name';

class _JwtConfig extends TomBaseServerConfiguration {
  _JwtConfig() : super([]);
  @override
  void setValues(Map<String, Object?> values) {}
}

/// Signs and verifies RS256 and ES256 with dart_jsonwebtoken's algorithms,
/// recording the calls; declines everything else, as BoringSSL's signer does.
class _RecordingSigner implements TomJwsSigner {
  final List<String> calls = [];

  bool _handles(String algorithm) =>
      algorithm == 'RS256' || algorithm == 'ES256';

  @override
  Uint8List? sign(String algorithm, jwt.JWTKey key, Uint8List body) {
    if (!_handles(algorithm)) return null;
    calls.add('sign $algorithm');
    return jwt.JWTAlgorithm.fromName(algorithm).sign(key, body);
  }

  @override
  bool? verify(
    String algorithm,
    jwt.JWTKey key,
    Uint8List body,
    Uint8List signature,
  ) {
    if (!_handles(algorithm)) return null;
    calls.add('verify $algorithm');
    return jwt.JWTAlgorithm.fromName(algorithm).verify(key, body, signature);
  }
}

String _mint({String? audience, String? issuer}) {
  final signing = TomJwtSigning.current;
  return TomServerJwtToken({
    'username': 'alice',
  }, audience: audience ?? signing.audience).getJWT(issuer ?? signing.issuer);
}

void main() {
  // A development fallback generates keys: into a temporary folder, never
  // into the user's ~/.tom/dev_keys.
  TomTestKeys.useTemporaryDevelopmentKeys();
  TomJwtConfiguration? original;
  late _RecordingSigner signer;

  setUp(() {
    original = TomJwtConfiguration.installedSignConfiguration;
    TomRuntime.reset();
    TomRuntime.addEnvironment(
      const TomEnvironment('dev', isDevelopment: true, isTest: true),
    );
    TomRuntime.setCurrentEnvironment('dev', '');
    signer = _RecordingSigner();
    TomJws.globalSettingSigner = signer;
  });

  tearDown(() {
    TomJws.globalSettingSigner = null;
    TomJwtConfiguration.installedSignConfiguration = original;
    TomJwtSigning.reset();
    TomRuntime.reset();
    TomPasswordPeppers.clear();
    TomServerConfigResourceProvider.loader = null;
  });

  group('verifyBearerToken through a native signer', () {
    for (final (name, algorithm, key) in [
      ('RS256', 'RS256', 'rsa_a_private.pem'),
      ('ES256', 'ES256', 'ec_private.pem'),
    ]) {
      test(
        '$name: the signer mints and verifies, and the claims are checked',
        () {
          installJwtSigning(
            _JwtConfig()
              ..jwtAlgorithm = algorithm
              ..jwtSigningKeyFile = _file(key)
              ..jwtAudience = 'tom-app',
          );
          final token = _mint();
          expect(signer.calls, ['sign $algorithm']);
          expect(verifyBearerToken(token), isNotNull);
          expect(signer.calls.last, 'verify $algorithm');

          // Each refusal dart_jsonwebtoken would make, made on the native path.
          final parts = token.split('.');
          final tampered =
              '${parts[0]}.${parts[1]}.${parts[2].replaceRange(2, 6, 'AAAA')}';
          expect(verifyBearerToken(tampered), isNull);
          expect(verifyBearerToken(_mint(issuer: 'someone-else')), isNull);
          expect(verifyBearerToken(_mint(audience: 'another-app')), isNull);
        },
      );
    }

    test('an HS256 deployment is verified in Dart: the signer declines', () {
      installJwtSigning(_JwtConfig()..jwtAlgorithm = 'HS256');
      final token = _mint();
      expect(verifyBearerToken(token), isNotNull);
      expect(signer.calls, isEmpty);
    });

    test('without a signer nothing changes', () {
      TomJws.globalSettingSigner = null;
      installJwtSigning(
        _JwtConfig()..jwtSigningKeyFile = _file('rsa_a_private.pem'),
      );
      expect(verifyBearerToken(_mint()), isNotNull);
      expect(verifyBearerToken(_mint(issuer: 'x')), isNull);
    });
  });

  group('TomPasswordPepperConfiguration', () {
    TomServerConfigResourceProvider provider(Map<String, dynamic> values) =>
        TomServerConfigResourceProvider.load(() => values);

    const k1 = 'a pepper key of at least sixteen bytes, v1';
    const k2 = 'a pepper key of at least sixteen bytes, v2';

    test('installs the keys and the current version', () {
      final installed = TomPasswordPepperConfiguration.installFromConfiguration(
        provider({
          'passwordPeppers': {'1': k1, 2: k2},
          'passwordPepperVersion': '2',
        }),
      );
      expect(installed, isTrue);
      expect(TomPasswordPeppers.currentVersion, 2);
      expect(TomPasswordPeppers.versions, containsAll([1, 2]));
      expect(TomPasswordHasher.currentHashSpec, endsWith(';pepper=2'));
    });

    test('configuring neither installs nothing', () {
      expect(
        TomPasswordPepperConfiguration.installFromConfiguration(provider({})),
        isFalse,
      );
      expect(TomPasswordPeppers.currentVersion, isNull);
    });

    for (final (key, values) in [
      (
        'configuration.password_peppers.incomplete',
        {'passwordPepperVersion': 1},
      ),
      (
        'configuration.password_peppers.incomplete',
        {
          'passwordPeppers': {'1': k1},
        },
      ),
      (
        'configuration.password_peppers.not_a_map',
        {'passwordPeppers': k1, 'passwordPepperVersion': 1},
      ),
      (
        'configuration.password_peppers.invalid_version',
        {
          'passwordPeppers': {'one': k1},
          'passwordPepperVersion': 1,
        },
      ),
      (
        'configuration.password_peppers.key_too_short',
        {
          'passwordPeppers': {'1': 'short'},
          'passwordPepperVersion': 1,
        },
      ),
      (
        'configuration.password_peppers.unknown_version',
        {
          'passwordPeppers': {'1': k1},
          'passwordPepperVersion': 2,
        },
      ),
    ]) {
      test('refuses a configuration: $key', () {
        expect(
          () => TomPasswordPepperConfiguration.installFromConfiguration(
            provider(values),
          ),
          throwsA(
            isA<TomConfigurationException>().having((e) => e.key, 'key', key),
          ),
        );
        expect(TomPasswordPeppers.currentVersion, isNull);
      });
    }

    test(
      'a hash made under a configured version verifies after a rotation',
      () {
        final saved = TomPasswordHasher.globalSettingDefaultHashSpec;
        addTearDown(
          () => TomPasswordHasher.globalSettingDefaultHashSpec = saved,
        );
        TomPasswordHasher.globalSettingDefaultHashSpec =
            'Argon2;2id,13,1,1024,1,32;utf8-nfkc';
        TomPasswordPepperConfiguration.installFromConfiguration(
          provider({
            'passwordPeppers': {'1': k1},
            'passwordPepperVersion': 1,
          }),
        );
        final (hash, spec) = TomPasswordHasher.hashPassword('secret');
        TomPasswordPepperConfiguration.installFromConfiguration(
          provider({
            'passwordPeppers': {'1': k1, '2': k2},
            'passwordPepperVersion': 2,
          }),
        );
        final result = TomPasswordHasher.verifyAndRehash('secret', hash, spec);
        expect(result.verified, isTrue);
        expect(result.newHashSpec, endsWith(';pepper=2'));
      },
    );
  });

  test('the fixtures this suite signs with exist', () {
    expect(File(_file('ec_private.pem')).existsSync(), isTrue);
  });
}
