/// JSON Web Encryption (RFC 7516), compact serialization, for a token
/// encrypted to an application's public key.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:pointycastle/export.dart' as pc;

import '../little_things/server_exception.dart';

/// A JWE could not be made or opened; the key says which.
///
/// | Key | Raised when |
/// | --- | --- |
/// | `jwe.unsupported_key` | The key is no RSA key of at least 2048 bits. |
/// | `jwe.malformed` | The text is no compact JWE of five parts, or its header is not JSON. |
/// | `jwe.unsupported_algorithm` | The header names another `alg` or `enc` than RSA-OAEP-256 and A256GCM. |
/// | `jwe.undecryptable` | The key does not open the content key, or the content fails its integrity check. |
class TomJweException extends TomServerException {
  /// A failure keyed [key].
  TomJweException(super.key, super.defaultUserMessage, {super.rootException});
}

/// JSON Web Encryption with RSA-OAEP-256 key transport (RFC 7518 §4.3) and
/// A256GCM content encryption (§5.3), in the compact serialization:
/// `header.encryptedKey.iv.ciphertext.tag`, each base64url.
///
/// A token minted for an application with an encryption key
/// (`TomApplicationEncryptionKeys`) is a signed JWT nested in a JWE
/// (`cty: JWT`, RFC 7519 §5.2): the application opens it with its private
/// key and presents the signed JWT inside, which the server verifies as
/// usual.
abstract final class TomJwe {
  /// The key-management algorithm.
  static const String algorithm = 'RSA-OAEP-256';

  /// The content-encryption algorithm.
  static const String encryption = 'A256GCM';

  static final Random _random = Random.secure();

  /// [plaintext] encrypted to [recipient]; [keyId] becomes the header's
  /// `kid`, [contentType] its `cty`.
  static String encrypt(
    String plaintext,
    pc.RSAPublicKey recipient, {
    String? keyId,
    String? contentType,
  }) {
    _requireStrength(recipient.modulus!);
    final header = base64Url
        .encode(
          utf8.encode(
            jsonEncode({
              'alg': algorithm,
              'enc': encryption,
              'kid': ?keyId,
              'cty': ?contentType,
            }),
          ),
        )
        .replaceAll('=', '');
    final contentKey = _bytes(32);
    final iv = _bytes(12);
    final oaep = pc.OAEPEncoding.withSHA256(pc.RSAEngine())
      ..init(true, pc.PublicKeyParameter<pc.RSAPublicKey>(recipient));
    final encryptedKey = oaep.process(contentKey);
    final gcm = pc.GCMBlockCipher(pc.AESEngine())
      ..init(
        true,
        pc.AEADParameters(
          pc.KeyParameter(contentKey),
          128,
          iv,
          Uint8List.fromList(ascii.encode(header)),
        ),
      );
    final sealed = gcm.process(Uint8List.fromList(utf8.encode(plaintext)));
    final ciphertext = sealed.sublist(0, sealed.length - 16);
    final tag = sealed.sublist(sealed.length - 16);
    return [
      header,
      _b64(encryptedKey),
      _b64(iv),
      _b64(ciphertext),
      _b64(tag),
    ].join('.');
  }

  /// The plaintext of [compact], opened with [privateKey].
  static String decrypt(String compact, pc.RSAPrivateKey privateKey) {
    final parts = compact.split('.');
    if (parts.length != 5) {
      throw TomJweException(
        'jwe.malformed',
        'A compact JWE has five parts; this has ${parts.length}.',
      );
    }
    final Map<String, Object?> header;
    try {
      header = (jsonDecode(utf8.decode(_unb64(parts[0]))) as Map)
          .cast<String, Object?>();
    } on Object catch (error) {
      throw TomJweException(
        'jwe.malformed',
        'The JWE header is not a JSON object.',
        rootException: error,
      );
    }
    if (header['alg'] != algorithm || header['enc'] != encryption) {
      throw TomJweException(
        'jwe.unsupported_algorithm',
        'The JWE uses ${header['alg']} / ${header['enc']}; only '
            '$algorithm / $encryption are accepted.',
      );
    }
    try {
      final oaep = pc.OAEPEncoding.withSHA256(pc.RSAEngine())
        ..init(false, pc.PrivateKeyParameter<pc.RSAPrivateKey>(privateKey));
      final contentKey = oaep.process(_unb64(parts[1]));
      final gcm = pc.GCMBlockCipher(pc.AESEngine())
        ..init(
          false,
          pc.AEADParameters(
            pc.KeyParameter(contentKey),
            128,
            _unb64(parts[2]),
            Uint8List.fromList(ascii.encode(parts[0])),
          ),
        );
      return utf8.decode(
        gcm.process(
          Uint8List.fromList([..._unb64(parts[3]), ..._unb64(parts[4])]),
        ),
      );
    } on Object catch (error) {
      throw TomJweException(
        'jwe.undecryptable',
        'The JWE does not open with this key.',
        rootException: error,
      );
    }
  }

  /// The RSA public key of [jwk] (`kty: RSA`, `n`, `e`).
  static pc.RSAPublicKey publicKeyOfJwk(Map<String, Object?> jwk) {
    try {
      if (jwk['kty'] != 'RSA') {
        throw TomJweException(
          'jwe.unsupported_key',
          'The key is a ${jwk['kty']} key, not an RSA one.',
        );
      }
      final key = jwt.JWTKey.fromJWK(jwk.cast<String, dynamic>());
      final public = (key as jwt.RSAPublicKey).key;
      _requireStrength(public.modulus!);
      return public;
    } on TomJweException {
      rethrow;
    } on Object catch (error) {
      throw TomJweException(
        'jwe.unsupported_key',
        'The key is no RSA public JWK.',
        rootException: error,
      );
    }
  }

  static void _requireStrength(BigInt modulus) {
    if (modulus.bitLength < 2048) {
      throw TomJweException(
        'jwe.unsupported_key',
        'An RSA key for JWE has at least 2048 bits; this has '
            '${modulus.bitLength}.',
      );
    }
  }

  static Uint8List _bytes(int length) => Uint8List.fromList([
    for (var i = 0; i < length; i++) _random.nextInt(256),
  ]);

  static String _b64(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  static Uint8List _unb64(String text) =>
      base64Url.decode(base64Url.normalize(text));
}
