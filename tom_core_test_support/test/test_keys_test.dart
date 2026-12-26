import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

void main() {
  group('TomTestKeys', () {
    test('TK-1: the keys of the test process are stable and are no '
        'development keys', () {
      expect(TomTestKeys.rsaPrivateKey.modulus!.bitLength, 2048);
      expect(
        TomTestKeys.rsaPublicKey.modulus,
        TomTestKeys.rsaPrivateKey.modulus,
      );
      expect(TomTestKeys.hmacSecret, hasLength(64));
      expect(TomTestKeys.hmacSecret, same(TomTestKeys.hmacSecret));
      expect(TomTestKeys.configuration.isDummy, isFalse);
      expect(TomTestKeys.rsaPrivateKeyPem, contains('PRIVATE KEY'));
      expect(TomTestKeys.rsaPublicKeyPem, contains('PUBLIC KEY'));
    });

    test('TK-2: the configuration signs and decrypts in every runtime', () {
      final token = TomServerJwtToken(
        {'sub': 'alice'},
        encryptedData: {'secret': 's-1'},
        signingConfiguration: TomTestKeys.configuration,
      ).getJWT('tom');
      final read = TomClientJwtToken(
        token,
        signingConfiguration: TomTestKeys.configuration,
      );
      expect(read.secretData, {'secret': 's-1'});
    });
  });

  group('useTemporaryDevelopmentKeys', () {
    TomTestKeys.useTemporaryDevelopmentKeys();

    test('TK-3: points the development keys at a temporary folder, not the '
        'home directory', () {
      final directory = TomDevelopmentKeys.directory!;
      expect(directory, startsWith(Directory.systemTemp.path));
      final home = Platform.environment['HOME'] ?? '';
      expect(directory, isNot('$home/.tom/dev_keys'));
      final keys = TomDevelopmentKeys.current;
      expect(
        File('$directory/${TomDevelopmentKeys.fileName}').existsSync(),
        isTrue,
      );
      expect(TomDevelopmentKeys.isDevelopmentKey(keys.hmacKey), isTrue);
    });
  });
}
