/// The SAML key material that needs no database: self-signed certificates,
/// the enveloped signer, XML Encryption of assertions and the response
/// validator decrypting one.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' as pc;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:xml/xml.dart';

import 'fixtures/saml_test_idp.dart';

const _acsUrl = 'https://app.example.test/saml/acs';
const _spEntityId = 'https://app.example.test/saml';
final _now = DateTime.utc(2026, 10, 13, 9, 30);

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

final pc.RSAPrivateKey _spKey = TomSamlCertificates.privateKeyOf(
  'test',
  samlFixture('sp_key.pem'),
);
final pc.RSAPrivateKey _otherKey = TomSamlCertificates.privateKeyOf(
  'test',
  samlFixture('idp_other_key.pem'),
);

pc.RSAPublicKey _publicOf(pc.RSAPrivateKey key) =>
    pc.RSAPublicKey(key.modulus!, key.publicExponent!);

TomSamlProviderConfig _provider() =>
    TomSamlProviderConfig.fromMap('corporate', {
      'issuer': 'https://idp.example.test/saml',
      'ssoUrl': 'https://idp.example.test/saml/sso',
      'idpCertificates': [samlFixture('idp_cert.pem')],
      'spEntityId': _spEntityId,
      'acsUrl': _acsUrl,
      'redirectUri': 'https://app.example.test/sso/callback',
    });

final _idp = SamlTestIdp();

/// A response to `_req1` whose assertion is signed, then encrypted to
/// [recipient]; the response signed over the encrypted assertion when
/// [signResponse].
XmlDocument _encryptedResponse(
  pc.RSAPublicKey recipient, {
  bool signResponse = false,
}) {
  final document = _idp.response(
    requestId: '_req1',
    acsUrl: _acsUrl,
    audience: _spEntityId,
    now: _now,
  );
  final assertion = SamlTestIdp.assertionOf(document);
  _idp.sign(assertion);
  final standalone = XmlDocument.parse(
    TomExclusiveCanonicalizer.canonicalize(assertion),
  ).rootElement;
  final encrypted = TomXmlEncryption.encryptAssertion(
    standalone.copy(),
    recipient,
  );
  final response = SamlTestIdp.responseOf(document);
  final index = response.children.indexOf(assertion);
  response.children[index] = encrypted;
  if (signResponse) _idp.sign(response);
  return document;
}

/// An `EncryptedAssertion` built here, independently of the encryptor:
/// AES-128-CBC content, its key transported with XML Encryption 1.1
/// `rsa-oaep`, SHA-256 and MGF1-SHA-256.
XmlElement _cbcEncrypted(XmlElement assertion, pc.RSAPublicKey recipient) {
  final random = Random.secure();
  Uint8List bytes(int n) =>
      Uint8List.fromList([for (var i = 0; i < n; i++) random.nextInt(256)]);
  final key = bytes(16);
  final iv = bytes(16);
  final plain = utf8.encode(TomExclusiveCanonicalizer.canonicalize(assertion));
  final pad = 16 - plain.length % 16;
  final padded = Uint8List.fromList([
    ...plain,
    ...List.filled(pad - 1, 0x2a),
    pad,
  ]);
  final cbc = pc.CBCBlockCipher(pc.AESEngine())
    ..init(true, pc.ParametersWithIV(pc.KeyParameter(key), iv));
  final sealed = Uint8List(padded.length);
  for (var o = 0; o < padded.length; o += 16) {
    cbc.processBlock(padded, o, sealed, o);
  }
  final oaep = pc.OAEPEncoding.withSHA256(pc.RSAEngine())
    ..init(true, pc.PublicKeyParameter<pc.RSAPublicKey>(recipient));
  final wrapped = oaep.process(key);
  return XmlDocument.parse(
    '<saml:EncryptedAssertion xmlns:saml="${TomSamlNames.assertion}">'
    '<xenc:EncryptedData xmlns:xenc="${TomXmlEncryption.namespace}" '
    'Type="${TomXmlEncryption.elementType}">'
    '<xenc:EncryptionMethod Algorithm="${TomXmlEncryption.aes128Cbc}"/>'
    '<xenc:CipherData><xenc:CipherValue>${base64.encode([...iv, ...sealed])}'
    '</xenc:CipherValue></xenc:CipherData>'
    '</xenc:EncryptedData>'
    '<xenc:EncryptedKey xmlns:xenc="${TomXmlEncryption.namespace}">'
    '<xenc:EncryptionMethod Algorithm="${TomXmlEncryption.rsaOaep}">'
    '<ds:DigestMethod xmlns:ds="${TomXmlDsig.namespace}" '
    'Algorithm="${TomXmlDsig.sha256}"/>'
    '<xenc11:MGF xmlns:xenc11="${TomXmlEncryption.namespaceVersion11}" '
    'Algorithm="${TomXmlEncryption.mgf1Sha256}"/>'
    '</xenc:EncryptionMethod>'
    '<xenc:CipherData><xenc:CipherValue>${base64.encode(wrapped)}'
    '</xenc:CipherValue></xenc:CipherData>'
    '</xenc:EncryptedKey>'
    '</saml:EncryptedAssertion>',
  ).rootElement;
}

void main() {
  group('TomSelfSignedCertificate', () {
    String certificate({BigInt? serial}) => TomSelfSignedCertificate.build(
      privateKey: _spKey,
      publicKey: _publicOf(_spKey),
      commonName: 'acme saml-sp',
      notBefore: DateTime.utc(2026, 12, 21),
      notAfter: DateTime.utc(2036, 12, 19),
      serial: serial ?? BigInt.from(4711),
    );

    test('holds the key it was made for, and is the same every time', () {
      final cert = certificate();
      expect(cert, certificate(), reason: 'deterministic');
      expect(cert, isNot(certificate(serial: BigInt.from(4712))));
      final key = TomSamlCertificates.publicKeyOf('test', cert);
      expect(key.modulus, _spKey.modulus);
      expect(key.publicExponent, _spKey.publicExponent);
    });

    test('is a valid self-signed certificate to OpenSSL', () async {
      final dir = Directory.systemTemp.createTempSync('tom_cert_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/cert.pem')
        ..writeAsStringSync(TomSelfSignedCertificate.pem(certificate()));
      final text = await Process.run('openssl', [
        'x509',
        '-in',
        file.path,
        '-noout',
        '-subject',
        '-dates',
        '-serial',
      ]);
      expect(text.exitCode, 0, reason: '${text.stderr}');
      expect('${text.stdout}', contains('acme saml-sp'));
      expect('${text.stdout}', contains('Dec 19 00:00:00 2036 GMT'));
      final verified = await Process.run('openssl', [
        'verify',
        '-CAfile',
        file.path,
        file.path,
      ]);
      expect(
        '${verified.stdout}',
        contains('OK'),
        reason: '${verified.stderr}',
      );
    }, skip: _openssl() ? null : 'openssl is not on the PATH');
  });

  group('TomXmlSignatureVerifier.signEnveloped', () {
    test('signs what the verifier accepts, its certificate in KeyInfo', () {
      final document = _idp.response(
        requestId: '_req1',
        acsUrl: _acsUrl,
        audience: _spEntityId,
        now: _now,
      );
      final assertion = SamlTestIdp.assertionOf(document);
      TomXmlSignatureVerifier.signEnveloped(
        assertion,
        _spKey,
        certificate: 'CERT',
      );
      TomXmlSignatureVerifier([_publicOf(_spKey)]).verify(assertion, document);
      expect(
        assertion
            .findAllElements('X509Certificate', namespaceUri: '*')
            .single
            .innerText,
        'CERT',
      );
      expect(
        () => TomXmlSignatureVerifier([
          _publicOf(_otherKey),
        ]).verify(assertion, document),
        _throwsKey('saml.signature.invalid'),
      );
      assertion.findAllElements('NameID', namespaceUri: '*').single.innerText =
          'mallory';
      expect(
        () => TomXmlSignatureVerifier([
          _publicOf(_spKey),
        ]).verify(assertion, document),
        _throwsKey('saml.signature.digest_mismatch'),
      );
    });
  });

  group('TomXmlEncryption', () {
    XmlElement assertion() => SamlTestIdp.assertionOf(
      _idp.response(
        requestId: '_req1',
        acsUrl: _acsUrl,
        audience: _spEntityId,
        now: _now,
      ),
    );

    test('an assertion encrypted to a key decrypts with it, not another', () {
      final source = XmlDocument.parse(
        TomExclusiveCanonicalizer.canonicalize(assertion()),
      ).rootElement;
      final encrypted = TomXmlEncryption.encryptAssertion(
        source.copy(),
        _publicOf(_spKey),
      );
      expect(encrypted.toXmlString(), isNot(contains('alice')));
      final decrypted = TomXmlEncryption.decryptAssertion(encrypted, [
        _otherKey,
        _spKey,
      ]);
      expect(
        decrypted.findAllElements('NameID', namespaceUri: '*').single.innerText,
        'alice',
      );
      expect(
        () => TomXmlEncryption.decryptAssertion(encrypted, [_otherKey]),
        _throwsKey('saml.encryption.undecryptable'),
      );
    });

    test('AES-CBC under RSA-OAEP with SHA-256 and MGF1-SHA-256', () {
      final decrypted = TomXmlEncryption.decryptAssertion(
        _cbcEncrypted(assertion(), _publicOf(_spKey)),
        [_spKey],
      );
      expect(
        decrypted.findAllElements('NameID', namespaceUri: '*').single.innerText,
        'alice',
      );
    });

    test('RSA PKCS #1 v1.5 key transport is refused', () {
      final encrypted = _cbcEncrypted(assertion(), _publicOf(_spKey));
      encrypted
          .findAllElements('EncryptionMethod', namespaceUri: '*')
          .last
          .setAttribute('Algorithm', '${TomXmlEncryption.namespace}rsa-1_5');
      expect(
        () => TomXmlEncryption.decryptAssertion(encrypted, [_spKey]),
        _throwsKey('saml.encryption.unsupported_algorithm'),
      );
    });

    test('an encrypted assertion without encrypted data is malformed', () {
      final empty = XmlDocument.parse(
        '<saml:EncryptedAssertion xmlns:saml="${TomSamlNames.assertion}"/>',
      ).rootElement;
      expect(
        () => TomXmlEncryption.decryptAssertion(empty, [_spKey]),
        _throwsKey('saml.encryption.malformed'),
      );
    });

    test('tampered content fails its integrity check', () {
      final encrypted = TomXmlEncryption.encryptAssertion(
        XmlDocument.parse(
          TomExclusiveCanonicalizer.canonicalize(assertion()),
        ).rootElement.copy(),
        _publicOf(_spKey),
      );
      final value = encrypted
          .findAllElements('CipherValue', namespaceUri: '*')
          .last;
      final bytes = base64.decode(value.innerText);
      bytes[bytes.length - 20] ^= 1;
      value.innerText = base64.encode(bytes);
      expect(
        () => TomXmlEncryption.decryptAssertion(encrypted, [_spKey]),
        _throwsKey('saml.encryption.undecryptable'),
      );
    });
  });

  group('TomSamlResponseValidator with an encrypted assertion', () {
    String encoded(XmlDocument document) => SamlTestIdp.encode(document);

    test('decrypts it and verifies the signature inside', () {
      final identity =
          TomSamlResponseValidator(
            _provider(),
            decryptionKeys: [_spKey],
          ).validate(
            encoded(_encryptedResponse(_publicOf(_spKey))),
            requestId: '_req1',
            now: _now,
          );
      expect(identity.subject, 'alice');
    });

    test('verifies a response signed over the encrypted assertion', () {
      final identity =
          TomSamlResponseValidator(
            _provider(),
            decryptionKeys: [_spKey],
          ).validate(
            encoded(_encryptedResponse(_publicOf(_spKey), signResponse: true)),
            requestId: '_req1',
            now: _now,
          );
      expect(identity.subject, 'alice');
    });

    test('is refused without a key, and with the wrong one', () {
      final response = encoded(_encryptedResponse(_publicOf(_spKey)));
      expect(
        () => TomSamlResponseValidator(
          _provider(),
        ).validate(response, requestId: '_req1', now: _now),
        _throwsKey('saml.response.encrypted_unsupported'),
      );
      expect(
        () => TomSamlResponseValidator(
          _provider(),
          decryptionKeys: [_otherKey],
        ).validate(response, requestId: '_req1', now: _now),
        _throwsKey('saml.encryption.undecryptable'),
      );
    });
  });
}

bool _openssl() {
  try {
    return Process.runSync('openssl', ['version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}
