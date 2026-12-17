/// `TomAesGcm` is tom_crypto's AES-256-GCM in its combined form, and its bytes
/// are the ones values were sealed with before: nonce (12) ‖ ciphertext ‖ tag
/// (16), the associated data a text in UTF-8. Values sealed by pointycastle's
/// GCM — the cipher it was built on — open, and its own values open there.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart'
    show AEADParameters, AESEngine, GCMBlockCipher, KeyParameter;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

Uint8List _pointycastle(
  bool seal,
  List<int> key,
  List<int> nonce,
  List<int> input,
  String aad,
) {
  final cipher = GCMBlockCipher(AESEngine())
    ..init(
      seal,
      AEADParameters(
        KeyParameter(Uint8List.fromList(key)),
        128,
        Uint8List.fromList(nonce),
        Uint8List.fromList(utf8.encode(aad)),
      ),
    );
  return cipher.process(Uint8List.fromList(input));
}

void main() {
  final random = Random(38);
  Uint8List bytes(int n) =>
      Uint8List.fromList([for (var i = 0; i < n; i++) random.nextInt(256)]);

  test('GCMF-01: values sealed by pointycastle open, and the other way', () {
    for (final length in [0, 1, 32, 100, 4096]) {
      final key = bytes(32);
      final plaintext = bytes(length);
      const aad = 'tom-data-key:k1';

      final nonce = bytes(12);
      final old = [
        ...nonce,
        ..._pointycastle(true, key, nonce, plaintext, aad),
      ];
      expect(TomAesGcm.open(key, old, aad), plaintext, reason: '$length');

      final sealed = TomAesGcm.seal(key, plaintext, aad);
      expect(sealed, hasLength(12 + length + 16));
      expect(
        _pointycastle(
          false,
          key,
          sealed.sublist(0, 12),
          sealed.sublist(12),
          aad,
        ),
        plaintext,
        reason: '$length',
      );
    }
  });

  test('GCMF-02: another aad, a changed byte or a short value is refused', () {
    final key = bytes(32);
    final sealed = TomAesGcm.seal(key, utf8.encode('value'), 'column:a');
    Matcher refused(String key) =>
        throwsA(isA<TomAeadException>().having((e) => e.key, 'key', key));
    expect(
      () => TomAesGcm.open(key, sealed, 'column:b'),
      refused(TomAeadException.authenticationFailedKey),
    );
    expect(
      () => TomAesGcm.open(
        key,
        Uint8List.fromList(sealed)..[14] ^= 1,
        'column:a',
      ),
      refused(TomAeadException.authenticationFailedKey),
    );
    expect(
      () => TomAesGcm.open(key, sealed.sublist(0, 27), 'column:a'),
      refused(TomAeadException.malformedKey),
    );
  });
}
