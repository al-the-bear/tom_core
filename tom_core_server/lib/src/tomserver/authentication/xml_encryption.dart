/// XML Encryption of SAML assertions (`EncryptedAssertion`, XML Encryption
/// 1.1): the content key transported with RSA-OAEP, the assertion encrypted
/// with AES-GCM or AES-CBC.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' as pc;
import 'package:xml/xml.dart';

import 'saml_provider.dart';
import 'saml_xml_signature.dart';

/// Decrypts and encrypts SAML assertions under XML Encryption.
///
/// The accepted profile, everything else refused:
///
/// | Part | Algorithms |
/// | --- | --- |
/// | Key transport | `rsa-oaep-mgf1p` and XML Encryption 1.1 `rsa-oaep`, the digest SHA-1, SHA-256 or SHA-512 and MGF1 with SHA-1 (`mgf1p`, and the default), SHA-256 or SHA-512 |
/// | Content | `aes128-gcm`, `aes256-gcm`, `aes128-cbc`, `aes256-cbc` |
///
/// RSA PKCS #1 v1.5 key transport (`rsa-1_5`) is refused: it is open to
/// padding-oracle attacks.
///
/// | Key | Refused because |
/// | --- | --- |
/// | `saml.encryption.malformed` | No `EncryptedData`, no `EncryptedKey`, a cipher value that is not base64, or a plaintext that is no SAML assertion. |
/// | `saml.encryption.unsupported_algorithm` | An algorithm outside the profile above. |
/// | `saml.encryption.undecryptable` | No configured key decrypts the content key, or the content fails its integrity check. |
abstract final class TomXmlEncryption {
  /// The XML Encryption namespace.
  static const String namespace = 'http://www.w3.org/2001/04/xmlenc#';

  /// The XML Encryption 1.1 namespace.
  static const String namespaceVersion11 = 'http://www.w3.org/2009/xmlenc11#';

  /// RSA-OAEP with SHA-1 and MGF1-SHA-1.
  static const String rsaOaepMgf1p = '${namespace}rsa-oaep-mgf1p';

  /// RSA-OAEP of XML Encryption 1.1; its digest and MGF are named inside.
  static const String rsaOaep = '${namespaceVersion11}rsa-oaep';

  /// MGF1 with SHA-1, the default.
  static const String mgf1Sha1 = '${namespaceVersion11}mgf1sha1';

  /// MGF1 with SHA-256.
  static const String mgf1Sha256 = '${namespaceVersion11}mgf1sha256';

  /// MGF1 with SHA-512.
  static const String mgf1Sha512 = '${namespaceVersion11}mgf1sha512';

  /// SHA-1, as XML Signature names it.
  static const String sha1 = 'http://www.w3.org/2000/09/xmldsig#sha1';

  /// AES-128 in CBC mode.
  static const String aes128Cbc = '${namespace}aes128-cbc';

  /// AES-256 in CBC mode.
  static const String aes256Cbc = '${namespace}aes256-cbc';

  /// AES-128 in GCM mode.
  static const String aes128Gcm = '${namespaceVersion11}aes128-gcm';

  /// AES-256 in GCM mode.
  static const String aes256Gcm = '${namespaceVersion11}aes256-gcm';

  /// The `EncryptedData` type of an encrypted element.
  static const String elementType = '${namespace}Element';

  static final Random _random = Random.secure();

  /// The assertion [encryptedAssertion] (a `saml:EncryptedAssertion`)
  /// holds, decrypted with the first of [keys] that opens its content key.
  /// The assertion is the root of a document of its own, which is what its
  /// own signature is verified in.
  static XmlElement decryptAssertion(
    XmlElement encryptedAssertion,
    List<pc.RSAPrivateKey> keys,
  ) {
    final data = _child(encryptedAssertion, namespace, 'EncryptedData');
    if (data == null) {
      throw _malformed('The encrypted assertion holds no EncryptedData.');
    }
    final dataAlgorithm = _algorithmOf(data);
    final encryptedKey =
        _descendant(data, 'EncryptedKey') ??
        _child(encryptedAssertion, namespace, 'EncryptedKey');
    if (encryptedKey == null) {
      throw _malformed('The encrypted assertion carries no EncryptedKey.');
    }
    final wrapped = _cipherValue(encryptedKey);
    final oaep = _oaepFor(_method(encryptedKey));
    final contentLength = _keyLength(dataAlgorithm);
    for (final key in keys) {
      final Uint8List contentKey;
      try {
        contentKey = oaep(key, wrapped);
      } on Object {
        continue;
      }
      if (contentKey.length != contentLength) continue;
      final plaintext = _decryptContent(
        dataAlgorithm,
        contentKey,
        _cipherValue(data),
      );
      return _assertionOf(plaintext);
    }
    throw TomSamlException(
      'saml.encryption.undecryptable',
      'No configured service-provider key decrypts the assertion.',
    );
  }

  /// [assertion] encrypted to [recipient] as a `saml:EncryptedAssertion`:
  /// AES-256-GCM content under a fresh key, the key transported with
  /// RSA-OAEP (SHA-1, MGF1-SHA-1) — the combination identity providers and
  /// service providers commonly share.
  static XmlElement encryptAssertion(
    XmlElement assertion,
    pc.RSAPublicKey recipient,
  ) {
    final contentKey = _bytes(32);
    final iv = _bytes(12);
    final cipher = pc.GCMBlockCipher(pc.AESEngine())
      ..init(
        true,
        pc.AEADParameters(pc.KeyParameter(contentKey), 128, iv, Uint8List(0)),
      );
    final sealed = cipher.process(
      Uint8List.fromList(utf8.encode(assertion.toXmlString())),
    );
    final wrapped = _rsaEncrypt(recipient, contentKey);
    return XmlDocument.parse(
      '<saml:EncryptedAssertion xmlns:saml="${TomSamlNames.assertion}">'
      '<xenc:EncryptedData xmlns:xenc="$namespace" Type="$elementType">'
      '<xenc:EncryptionMethod Algorithm="$aes256Gcm"/>'
      '<ds:KeyInfo xmlns:ds="${TomXmlDsig.namespace}">'
      '<xenc:EncryptedKey>'
      '<xenc:EncryptionMethod Algorithm="$rsaOaepMgf1p">'
      '<ds:DigestMethod Algorithm="$sha1"/>'
      '</xenc:EncryptionMethod>'
      '<xenc:CipherData><xenc:CipherValue>${base64.encode(wrapped)}'
      '</xenc:CipherValue></xenc:CipherData>'
      '</xenc:EncryptedKey>'
      '</ds:KeyInfo>'
      '<xenc:CipherData><xenc:CipherValue>'
      '${base64.encode([...iv, ...sealed])}'
      '</xenc:CipherValue></xenc:CipherData>'
      '</xenc:EncryptedData>'
      '</saml:EncryptedAssertion>',
    ).rootElement.copy();
  }

  /// The RSA-OAEP decryption [method] names: XML Encryption 1.1 lets the
  /// digest of the label and the MGF1 digest differ, with SHA-1 the default
  /// of both; `rsa-oaep-mgf1p` fixes MGF1 to SHA-1.
  static Uint8List Function(pc.RSAPrivateKey, Uint8List) _oaepFor(
    XmlElement method,
  ) {
    final algorithm = method.getAttribute('Algorithm') ?? '';
    final digest = _descendant(
      method,
      'DigestMethod',
    )?.getAttribute('Algorithm');
    final mgf = _descendant(method, 'MGF')?.getAttribute('Algorithm');
    final label = _digestOf(digest ?? sha1);
    final mask = switch ((algorithm, mgf)) {
      (rsaOaepMgf1p, null) => _digestOf(sha1),
      (rsaOaep, null) || (rsaOaep, mgf1Sha1) => _digestOf(sha1),
      (rsaOaep, mgf1Sha256) => _digestOf(TomXmlDsig.sha256),
      (rsaOaep, mgf1Sha512) => _digestOf(TomXmlDsig.sha512),
      _ => null,
    };
    if (label == null || mask == null) {
      throw _unsupported(
        '$algorithm${digest == null ? '' : ' with $digest'}'
        '${mgf == null ? '' : ' and $mgf'}',
      );
    }
    return (key, input) {
      final cipher = pc.OAEPEncoding.withCustomDigest(label, pc.RSAEngine())
        ..init(false, pc.PrivateKeyParameter<pc.RSAPrivateKey>(key));
      cipher.mgf1Hash = mask();
      return cipher.process(input);
    };
  }

  static pc.Digest Function()? _digestOf(String algorithm) =>
      switch (algorithm) {
        sha1 => pc.SHA1Digest.new,
        TomXmlDsig.sha256 => pc.SHA256Digest.new,
        TomXmlDsig.sha512 => pc.SHA512Digest.new,
        _ => null,
      };

  static int _keyLength(String algorithm) => switch (algorithm) {
    aes128Cbc || aes128Gcm => 16,
    aes256Cbc || aes256Gcm => 32,
    _ => throw _unsupported(algorithm),
  };

  static Uint8List _decryptContent(
    String algorithm,
    Uint8List key,
    Uint8List value,
  ) {
    try {
      if (algorithm == aes128Gcm || algorithm == aes256Gcm) {
        if (value.length < 12 + 16) throw _undecryptable('too short');
        final cipher = pc.GCMBlockCipher(pc.AESEngine())
          ..init(
            false,
            pc.AEADParameters(
              pc.KeyParameter(key),
              128,
              value.sublist(0, 12),
              Uint8List(0),
            ),
          );
        return cipher.process(value.sublist(12));
      }
      if (value.length < 32 || value.length % 16 != 0) {
        throw _undecryptable('not whole blocks');
      }
      final cipher = pc.CBCBlockCipher(pc.AESEngine())
        ..init(
          false,
          pc.ParametersWithIV(pc.KeyParameter(key), value.sublist(0, 16)),
        );
      final body = value.sublist(16);
      final out = Uint8List(body.length);
      for (var offset = 0; offset < body.length; offset += 16) {
        cipher.processBlock(body, offset, out, offset);
      }
      // XML Encryption's padding: the last byte counts the padding bytes,
      // whose other values are arbitrary.
      final pad = out.last;
      if (pad < 1 || pad > 16) throw _undecryptable('bad padding');
      return out.sublist(0, out.length - pad);
    } on TomSamlException {
      rethrow;
    } on Object catch (error) {
      throw TomSamlException(
        'saml.encryption.undecryptable',
        'The encrypted assertion does not decrypt under its content key.',
        rootException: error,
      );
    }
  }

  static XmlElement _assertionOf(Uint8List plaintext) {
    final XmlDocument document;
    try {
      document = XmlDocument.parse(utf8.decode(plaintext));
    } on Object catch (error) {
      throw TomSamlException(
        'saml.encryption.malformed',
        'The decrypted assertion is not XML.',
        rootException: error,
      );
    }
    if (document.children.any((node) => node is XmlDoctype)) {
      throw TomSamlException(
        'saml.response.doctype',
        'The decrypted assertion declares a document type.',
      );
    }
    final root = document.rootElement;
    if (root.name.local != 'Assertion' ||
        root.name.namespaceUri != TomSamlNames.assertion) {
      throw _malformed('The decrypted content is not a SAML assertion.');
    }
    return root;
  }

  static Uint8List _rsaEncrypt(pc.RSAPublicKey key, Uint8List input) {
    final cipher = pc.OAEPEncoding.withSHA1(pc.RSAEngine())
      ..init(true, pc.PublicKeyParameter<pc.RSAPublicKey>(key));
    return cipher.process(input);
  }

  static String _algorithmOf(XmlElement encrypted) =>
      _method(encrypted).getAttribute('Algorithm') ?? '';

  static XmlElement _method(XmlElement encrypted) {
    final method = _child(encrypted, namespace, 'EncryptionMethod');
    if (method == null) {
      throw _malformed('<${encrypted.name.local}> names no EncryptionMethod.');
    }
    return method;
  }

  static Uint8List _cipherValue(XmlElement encrypted) {
    final data = _child(encrypted, namespace, 'CipherData');
    final value = data == null ? null : _child(data, namespace, 'CipherValue');
    if (value == null) {
      throw _malformed('<${encrypted.name.local}> carries no CipherValue.');
    }
    try {
      return base64.decode(value.innerText.replaceAll(RegExp(r'\s+'), ''));
    } on FormatException catch (error) {
      throw TomSamlException(
        'saml.encryption.malformed',
        'A CipherValue is not base64.',
        rootException: error,
      );
    }
  }

  static XmlElement? _child(XmlElement parent, String ns, String local) {
    for (final child in parent.childElements) {
      if (child.name.local == local && child.name.namespaceUri == ns) {
        return child;
      }
    }
    return null;
  }

  static XmlElement? _descendant(XmlElement parent, String local) {
    for (final element in parent.descendantElements) {
      if (element.name.local == local) return element;
    }
    return null;
  }

  static Uint8List _bytes(int length) => Uint8List.fromList([
    for (var i = 0; i < length; i++) _random.nextInt(256),
  ]);

  static TomSamlException _undecryptable(String reason) => TomSamlException(
    'saml.encryption.undecryptable',
    'The encrypted assertion does not decrypt under its content key: '
        '$reason.',
  );

  static TomSamlException _malformed(String message) =>
      TomSamlException('saml.encryption.malformed', message);

  static TomSamlException _unsupported(String algorithm) => TomSamlException(
    'saml.encryption.unsupported_algorithm',
    'The encryption algorithm $algorithm is not supported.',
    parameters: {'algorithm': algorithm},
  );
}
