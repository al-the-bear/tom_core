// `SecretKey` is `dart_jsonwebtoken`'s, and tom_crypto does not re-export it —
// so a test that wants to read the installed HMAC key back out reaches for the
// package directly, exactly as `jwt_signing.dart` does.
import 'dart:io';

import 'package:tom_core_server/tom_core_server.dart';
import 'package:test/test.dart';

/// A concrete configuration whose JWT fields the test sets directly.
///
/// [setValues] is overridden to do nothing so no generated reflection is
/// involved: what is under test is what [installJwtSigning] makes of the three
/// fields, not how they came to be filled.
class _JwtConfig extends TomBaseServerConfiguration {
  _JwtConfig() : super([]);
  @override
  void setValues(Map<String, Object?> values) {}
}

/// An RSA pair of the operator's own: the generated one in
/// `test/fixtures/jwt/` (not the development keys of the machine, which
/// tom_crypto treats as development keys wherever they appear, configured or
/// not).
final _pubPem = File('test/fixtures/jwt/rsa_a_public.pem').readAsStringSync();
final _privPem = File('test/fixtures/jwt/rsa_a_private.pem').readAsStringSync();

_JwtConfig _fullyConfigured() => _JwtConfig()
  ..jwtAlgorithm = 'HS256'
  ..jwtSharedSecretKey = 'a-secret-nobody-published'
  ..jwtRsaPrivKey = _privPem
  ..jwtRsaPubKey = _pubPem;

void main() {
  // `TomJwtConfiguration.defaultSignConfiguration` and the runtime's current
  // environment are both process-global, and installJwtSigning writes the
  // first while reading the second. Restoring both around every test keeps the
  // cases independent of one another and of whatever ran before this file.
  TomJwtConfiguration? originalSigning;
  late Directory devKeys;

  setUp(() {
    originalSigning = TomJwtConfiguration.installedSignConfiguration;
    TomRuntime.reset();
    // A development fallback generates keys: into a folder of this test, never
    // into the user's ~/.tom/dev_keys.
    devKeys = Directory.systemTemp.createTempSync('tom_server_dev_keys_');
    TomDevelopmentKeys.globalSettingDirectory = devKeys.path;
    TomDevelopmentKeys.reset();
  });

  tearDown(() {
    TomJwtConfiguration.installedSignConfiguration = originalSigning;
    TomJwtSigning.reset();
    TomRuntime.reset();
    TomDevelopmentKeys.globalSettingDirectory = null;
    TomDevelopmentKeys.reset();
    devKeys.deleteSync(recursive: true);
  });

  File devKeysFile() => File('${devKeys.path}/${TomDevelopmentKeys.fileName}');

  void selectEnvironment({required bool development}) {
    TomRuntime.addEnvironment(
      TomEnvironment(
        development ? 'dev' : 'prod',
        isDevelopment: development,
        isTest: development,
      ),
    );
    TomRuntime.setCurrentEnvironment(development ? 'dev' : 'prod', '');
  }

  // The three JWT fields are the signing keys: a deployment that sets
  // `jwtSharedSecretKey` signs with it, not with a default. Two servers trust
  // each other's tokens because they share a configured secret, never because
  // they share a fallback. These tests fix that the fields are the signing
  // keys, and that a server which did not supply them says so.
  group('installJwtSigning reads the configured key material', () {
    test('a configured shared secret becomes the signing key', () {
      selectEnvironment(development: false);
      final installed = installJwtSigning(_fullyConfigured());
      expect(installed.key, isA<SecretKey>());
      expect((installed.key as SecretKey).key, 'a-secret-nobody-published');
    });

    test('the installed configuration becomes the process default', () {
      selectEnvironment(development: false);
      final installed = installJwtSigning(_fullyConfigured());
      expect(
        TomJwtConfiguration.defaultSignConfiguration,
        same(installed),
        reason:
            'every token minted or verified in this process reads the default; '
            'a returned-but-not-installed configuration would sign nothing',
      );
    });

    test('a fully configured server is not a dummy configuration', () {
      selectEnvironment(development: false);
      expect(installJwtSigning(_fullyConfigured()).isDummy, isFalse);
    });

    test('the configured RSA pair is what encrypts the payload', () {
      selectEnvironment(development: false);
      final installed = installJwtSigning(_fullyConfigured());
      expect(installed.decrypt(installed.encrypt('payload')), 'payload');
    });

    test('two servers configured alike arrive at the same signing key', () {
      // This is the property the advanced sample's cross-server trust rests
      // on, and it has to be configured rather than inherited from a shared
      // default: set the same secret in both deployments and their tokens
      // verify against each other; set it in one only and they do not.
      selectEnvironment(development: false);
      final auth = installJwtSigning(_fullyConfigured());
      final app = installJwtSigning(_fullyConfigured());
      expect((app.key as SecretKey).key, (auth.key as SecretKey).key);

      final divergent = installJwtSigning(
        _fullyConfigured()..jwtSharedSecretKey = 'a-different-secret',
      );
      expect(
        (divergent.key as SecretKey).key,
        isNot((auth.key as SecretKey).key),
      );
    });
  });

  // A server that supplied no key material still has to start in development,
  // or the sample could not be run at all; what it must not do is start that
  // way anywhere else. The development keys are a fallback generated for the
  // machine, not keys a deployment chose, so outside development they are
  // refused.
  // The guide is the artefact a deployment reads before it writes a `.env`, and
  // it once said the opposite of the truth in one place while saying the truth
  // in another: a blockquote beside the configuration base called the JWT
  // fields "carried, not used: nothing in this library reads them", two hundred
  // lines above the section describing what `installJwtSigning` does with them.
  // A reader who met the blockquote first would conclude the framework ignores
  // their signing configuration and assemble it themselves.
  //
  // Pinned here rather than in a documentation sweep because the fact being
  // claimed is this function's: it reads the three fields, so the sentence that
  // says nothing does is false exactly while this file exists.
  group('the guide says these fields are read', () {
    final guide = File('doc/configuration.md').readAsStringSync();

    test('no passage claims the library reads none of them', () {
      for (final denial in [
        'carried, not used',
        'nothing in this library reads them',
        'read by nothing',
      ]) {
        expect(
          guide,
          isNot(contains(denial)),
          reason:
              'doc/configuration.md still says the JWT fields are unread; '
              '`installJwtSigning` reads all three, and a deployment that '
              'believes the denial will assemble its own signing configuration',
        );
      }
    });

    test('the guide names the function that reads them', () {
      expect(guide, contains('installJwtSigning'));
      expect(guide, contains('jwtSharedSecretKey'));
    });
  });

  group('installJwtSigning refuses development keys outside development', () {
    test(
      'an unconfigured server boots in development on the development keys',
      () {
        // RS256 by default, so the fallback is the development RSA pair — named by
        // its thumbprint like any configured key.
        selectEnvironment(development: true);
        final installed = installJwtSigning(_JwtConfig());
        expect(installed.isDummy, isTrue);
        expect(installed.key, isNot(isA<SecretKey>()));
        expect(installed.keyId, isNotNull);
        expect(TomJwtSigning.current.algorithm, TomJwtAlgorithm.rs256);
      },
    );

    test('an unconfigured HS256 server boots in development on the development '
        'secret', () {
      selectEnvironment(development: true);
      final installed = installJwtSigning(_JwtConfig()..jwtAlgorithm = 'HS256');
      expect(
        (installed.key as SecretKey).key,
        TomDevelopmentKeys.current.hmacSecret,
      );
    });

    test('an unconfigured server refuses to boot in production', () {
      selectEnvironment(development: false);
      expect(
        () => installJwtSigning(_JwtConfig()),
        throwsA(isA<TomSigningKeyException>()),
      );
    });

    test('a refused boot generates no development keys', () {
      selectEnvironment(development: false);
      expect(
        () => installJwtSigning(_JwtConfig()..jwtAlgorithm = 'HS256'),
        throwsA(isA<TomSigningKeyException>()),
      );
      expect(devKeysFile().existsSync(), isFalse);
    });

    test('two unconfigured development servers of one machine agree, on keys '
        'generated for it', () {
      // The advanced sample's auth server signs, its app server verifies:
      // without configuration both read the machine's development keys.
      selectEnvironment(development: true);
      final auth = installJwtSigning(_JwtConfig());
      expect(devKeysFile().existsSync(), isTrue);
      TomDevelopmentKeys.reset();
      final app = installJwtSigning(_JwtConfig());
      expect(app.keyId, auth.keyId);
      expect(app.rsaPublicKey.modulus, auth.rsaPublicKey.modulus);
    });

    test('the refusal names the fields that were not configured', () {
      selectEnvironment(development: false);
      expect(
        () => installJwtSigning(_JwtConfig()),
        throwsA(
          isA<TomSigningKeyException>().having(
            (e) => e.toString(),
            'message',
            allOf(
              contains('jwtSigningKeyFile'),
              contains('jwtRsaPrivKey'),
              contains('jwtRsaPubKey'),
            ),
          ),
        ),
      );
    });

    test('the refusal leaves the process default untouched', () {
      // A half-installed signing configuration would be worse than none: the
      // server would be dead but the isolate's default would carry the very
      // development key the refusal exists to prevent.
      selectEnvironment(development: false);
      final before = TomJwtConfiguration.installedSignConfiguration;
      expect(() => installJwtSigning(_JwtConfig()), throwsA(isA<Exception>()));
      expect(TomJwtConfiguration.installedSignConfiguration, same(before));
    });

    test(
      'a configured RSA pair alone does not clear the development secret',
      () {
        // Partial configuration is the interesting case, because it is what a
        // reader who set one of the three variables produces. Two real keys and
        // one development key is a development signing key.
        selectEnvironment(development: false);
        final partial = _JwtConfig()
          ..jwtAlgorithm = 'HS256'
          ..jwtRsaPrivKey = _privPem
          ..jwtRsaPubKey = _pubPem;
        expect(
          () => installJwtSigning(partial),
          throwsA(
            isA<TomSigningKeyException>().having(
              (e) => e.toString(),
              'message',
              allOf(
                contains('jwtSharedSecretKey'),
                isNot(contains('jwtRsaPrivKey')),
              ),
            ),
          ),
        );
      },
    );

    test(
      'a configured secret alone does not clear the development RSA pair',
      () {
        selectEnvironment(development: false);
        final partial = _JwtConfig()
          ..jwtAlgorithm = 'HS256'
          ..jwtSharedSecretKey = 'a-secret';
        expect(
          () => installJwtSigning(partial),
          throwsA(isA<TomSigningKeyException>()),
        );
      },
    );

    test('a blank value counts as unconfigured, not as a key', () {
      // `JWT_SHARED_SECRET_KEY=` in a `.env` file yields the empty string, and
      // an empty HMAC secret is not a secret. Treating it as one would let the
      // guard pass on a variable the operator plainly failed to fill in.
      selectEnvironment(development: false);
      final blank = _fullyConfigured()..jwtSharedSecretKey = '   ';
      expect(
        () => installJwtSigning(blank),
        throwsA(isA<TomSigningKeyException>()),
      );
    });

    test('a server that never declared an environment is not development', () {
      // `TomRuntime.reset()` leaves no current environment, which is the state
      // of a boot that forgot `setCurrentEnvironment`. The guard resolves that
      // to "not development" rather than to an environment lookup failure: a
      // deployment that never said it was a development server has not said so.
      expect(
        () => installJwtSigning(_JwtConfig()),
        throwsA(isA<TomSigningKeyException>()),
      );
    });

    test('TOM_DEV_MODE=TRUE does not let a production server boot on the '
        'development keys; development mode set in code does', () {
      // Environment names are free, so the flags decide: a deployment that
      // runs as production keeps refusing although a stray TOM_DEV_MODE=TRUE
      // was left in its image or pod spec.
      final realReader = TomDevMode.environmentReader;
      addTearDown(() {
        TomDevMode.environmentReader = realReader;
        TomDevMode.enabled = null;
      });
      TomDevMode.environmentReader = () => 'TRUE';
      selectEnvironment(development: false);
      expect(TomDevMode.isVariableIgnored, isTrue);
      expect(
        () => installJwtSigning(_JwtConfig()),
        throwsA(isA<TomSigningKeyException>()),
      );
      TomDevMode.enabled = true;
      expect(installJwtSigning(_JwtConfig()).isDummy, isTrue);
    });

    test('a fully configured server boots in production', () {
      // The mirror of the refusal, and the reason the guard is on the key
      // material rather than on the environment: production is exactly where a
      // configured server must start.
      selectEnvironment(development: false);
      expect(() => installJwtSigning(_fullyConfigured()), returnsNormally);
    });
  });
}
