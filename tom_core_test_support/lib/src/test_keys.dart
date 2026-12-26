/// Keys a test signs and encrypts with: generated once per test process, never
/// committed, never the development keys of the machine the tests run on.
library;

import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

/// The keys of the test process: an RSA pair (2048 bits) and an HMAC secret,
/// generated on first use and kept for the rest of the process, so tokens a
/// suite mints in one test verify in the next.
///
/// A test that needs fixed keys uses these, not tom_crypto's development keys
/// (`TomDevelopmentKeys`), which belong to the user's machine and are refused
/// outside development. A test that reaches a development fallback on purpose
/// calls [useTemporaryDevelopmentKeys], so the fallback writes its keys into a
/// temporary folder instead of the user's `~/.tom/dev_keys`.
abstract final class TomTestKeys {
  static final _pair = getRsaKeyPair(RsaKeyHelper.getSecureRandom());

  /// The RSA private key of the test process.
  static final RSAPrivateKey rsaPrivateKey = _pair.privateKey as RSAPrivateKey;

  /// The public key of [rsaPrivateKey].
  static final RSAPublicKey rsaPublicKey = _pair.publicKey as RSAPublicKey;

  /// [rsaPrivateKey] as PEM (PKCS #1, `RSA PRIVATE KEY`), which OpenSSL and
  /// BoringSSL read.
  static String get rsaPrivateKeyPem =>
      RsaKeyHelper.encodePrivateKeyToPemPKCS1(rsaPrivateKey);

  /// [rsaPublicKey] as PEM (PKCS #1, `RSA PUBLIC KEY`).
  static String get rsaPublicKeyPem =>
      RsaKeyHelper.encodePublicKeyToPemPKCS1(rsaPublicKey);

  /// An HMAC secret of the test process: 32 random bytes, hex.
  static final String hmacSecret = () {
    final random = Random.secure();
    return List.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }();

  /// [hmacSecret] as a signing key.
  static SecretKey get hmacKey => SecretKey(hmacSecret);

  /// A configuration of these keys (HS256): not a development configuration,
  /// so it signs, encrypts and decrypts in every runtime.
  static TomJwtConfiguration get configuration => TomJwtConfiguration(
    hmacKey,
    JWTAlgorithm.HS256,
    rsaPrivateKey,
    rsaPublicKey,
  );

  /// Points tom_crypto's development keys at a temporary folder for the tests
  /// of the calling file (or group), so a test that reaches a development
  /// fallback never writes into the user's `~/.tom/dev_keys`. Call it at the
  /// top of `main` or of a group.
  static void useTemporaryDevelopmentKeys() {
    late Directory directory;
    setUpAll(() {
      directory = Directory.systemTemp.createTempSync('tom_dev_keys_');
      TomDevelopmentKeys.globalSettingDirectory = directory.path;
      TomDevelopmentKeys.reset();
    });
    tearDownAll(() {
      TomDevelopmentKeys.globalSettingDirectory = null;
      TomDevelopmentKeys.reset();
      directory.deleteSync(recursive: true);
    });
  }
}
