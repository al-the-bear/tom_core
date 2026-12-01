/// The JWT configuration the suites that issue tokens install: keys of the
/// test suite's own, not tom_crypto's published sample keys.
///
/// tom_crypto refuses its sample keys outside development mode and outside a
/// development or test runtime, and a suite that issues tokens without
/// installing keys is exactly the program that refusal is for. Switching
/// development mode on instead would also relax what some of these suites
/// test (the boot warning about unenforced resource-key grants, for one), so
/// they install real keys, as a deployment does.
library;

import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:tom_core_server/tom_core_server.dart';

/// The HMAC secret of [testJwtConfiguration]; known to nobody outside the
/// test suite, and not tom_crypto's sample secret.
const String testJwtSecret = 'tom-core-server-test-suite-secret';

/// HS256 over [testJwtSecret], with the generated RSA pair of
/// `test/fixtures/jwt/` (`rsa_a`) for the encrypted payload.
TomJwtConfiguration testJwtConfiguration() => TomJwtConfiguration(
  jwt.SecretKey(testJwtSecret),
  jwt.JWTAlgorithm.HS256,
  RsaKeyHelper.parsePrivateKeyFromPem(
    File('test/fixtures/jwt/rsa_a_private.pem').readAsStringSync(),
  ),
  RsaKeyHelper.parsePublicKeyFromPem(
    File('test/fixtures/jwt/rsa_a_public.pem').readAsStringSync(),
  ),
);

/// Installs [testJwtConfiguration] as the process default; a suite calls it
/// from `setUpAll`.
void installTestJwtConfiguration() {
  TomJwtConfiguration.defaultSignConfiguration = testJwtConfiguration();
}
