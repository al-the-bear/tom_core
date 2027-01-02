/// The XML profile the SAML identity provider reads and signs under:
/// ECDSA-SHA256 beside RSA-SHA256 (RFC 4051 section 3.3), the one hardened
/// parse of a SAML message ([TomSamlXml]), the HTTP-Redirect binding's query
/// signature ([TomSamlRedirectBinding]) and the signature-wrapping corpus of
/// POST-binding requests ([TomXmlSignatureVerifier.verifyMessage]).
///
/// | Case | Refused as |
/// | ---- | ---------- |
/// | W1 unsigned request | `saml.signature.missing` |
/// | W2 the signed request moved under `Extensions` of a forged one | `saml.signature.missing` |
/// | W3 a second, unsigned request carrying the original's signature | `saml.signature.wrong_reference` |
/// | W4 a duplicated ID | `saml.signature.wrong_reference` |
/// | W5 a comment injected into the `Issuer` | read as signed: the whole value |
/// | W6 a comment injected and the `Issuer` changed | `saml.signature.digest_mismatch` |
/// | W7 a reference to another ID | `saml.signature.wrong_reference` |
/// | W8 a key not trusted | `saml.signature.invalid` |
/// | W9 the signature below its element | `saml.signature.missing` |
/// | W10 a SHA-1 signature | `saml.signature.unsupported_algorithm` |
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:pointycastle/export.dart' as pc;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:xml/xml.dart';

import 'fixtures/saml_test_idp.dart';

const _protocol = 'urn:oasis:names:tc:SAML:2.0:protocol';
const _assertion = 'urn:oasis:names:tc:SAML:2.0:assertion';
const _spEntityId = 'https://sp.example.test/saml';

final _rsaKey = TomSamlCertificates.privateKeyOf(
  'sp',
  samlFixture('sp_key.pem'),
);
final _rsaPublic = TomSamlCertificates.verificationKeyOf(
  'sp',
  samlFixture('sp_cert.pem'),
);
final _otherPublic = TomSamlCertificates.verificationKeyOf(
  'other',
  samlFixture('idp_other_cert.pem'),
);
final _ecKey = jwt.ECPrivateKey(samlFixture('sp_ec_key.pem')).key;
final _ecPublic = TomSamlCertificates.verificationKeyOf(
  'sp-ec',
  samlFixture('sp_ec_cert.pem'),
);

BigInt _hex(String value) => BigInt.parse(value, radix: 16);

String _hexOf(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

/// An `AuthnRequest` with [id], unsigned.
String _authnRequest({String id = '_r1', String issuer = _spEntityId}) =>
    '<samlp:AuthnRequest xmlns:samlp="$_protocol" xmlns:saml="$_assertion" '
    'ID="$id" Version="2.0" IssueInstant="2027-01-02T09:00:00Z" '
    'Destination="https://idp.example.test/t/acme/saml/sso" '
    'AssertionConsumerServiceURL="https://sp.example.test/saml/acs">'
    '<saml:Issuer>$issuer</saml:Issuer>'
    '<samlp:NameIDPolicy AllowCreate="true"/>'
    '</samlp:AuthnRequest>';

/// [xml] parsed and its root signed with [key].
XmlDocument _signed(String xml, pc.PrivateKey key) {
  final document = XmlDocument.parse(xml);
  TomXmlSignatureVerifier.signEnveloped(document.rootElement, key);
  return document;
}

/// [document] written out and read back as a POST-binding request is read.
XmlDocument _roundTrip(XmlDocument document) => TomSamlXml.parse(
  base64.encode(utf8.encode(document.toXmlString())),
  kind: TomSamlMessageKind.request,
  roots: const {'AuthnRequest', 'LogoutRequest'},
);

Matcher _refusedWith(String key) =>
    throwsA(isA<TomSamlException>().having((e) => e.key, 'key', key));

void _verify(XmlDocument document, List<pc.PublicKey> keys) =>
    TomXmlSignatureVerifier(keys).verifyMessage(document);

XmlElement _child(XmlElement parent, String local) =>
    parent.childElements.firstWhere((e) => e.name.local == local);

void main() {
  group('ECDSA-SHA256', () {
    // RFC 6979 appendix A.2.5: P-256, SHA-256, message "sample".
    final domain = pc.ECDomainParameters('secp256r1');
    final vectorKey = pc.ECPrivateKey(
      _hex('C9AFA9D845BA75166B5C215767B1D6934E50C3DB36E89B127B8A622B120F6721'),
      domain,
    );
    final vectorPublic = pc.ECPublicKey(
      domain.curve.createPoint(
        _hex(
          '60FED4BA255A9D31C961EB74C6356D68C049B8923B61FA6CE669622E60F29FB6',
        ),
        _hex(
          '7903FE1008B8BC99A41AE9E95628BC64F2F1B20C2D7E9F5177A3C294D4462299',
        ),
      ),
      domain,
    );
    const expected =
        'EFD48B2AACB6A8FD1140DD9CD45E81D69D2C877B56AAF991C34D0EA84EAF3716'
        'F7CB1C942D657C41D436C7A1B6E29F65F3E900DBB9AFF4064DC4AB2F843ACDA8';

    test('signs the known-answer vector of RFC 6979 as raw r||s', () {
      final signature = TomXmlSignatureVerifier.signEcdsa(
        vectorKey,
        utf8.encode('sample'),
      );
      expect(signature, hasLength(64));
      expect(_hexOf(signature), expected);
    });

    test('verifies the vector, and nothing changed', () {
      final signature = TomXmlSignatureVerifier.signEcdsa(
        vectorKey,
        utf8.encode('sample'),
      );
      bool verifies(List<int> data, List<int> value, {pc.PublicKey? key}) =>
          TomXmlSignatureVerifier.verifySignatureValue(
            TomXmlDsig.ecdsaSha256,
            key ?? vectorPublic,
            data,
            value,
          );
      expect(verifies(utf8.encode('sample'), signature), isTrue);
      expect(verifies(utf8.encode('simple'), signature), isFalse);
      final flipped = Uint8List.fromList(signature)..[10] ^= 1;
      expect(verifies(utf8.encode('sample'), flipped), isFalse);
      // DER, or any other length than 64, is not XML Signature's form.
      expect(
        verifies(utf8.encode('sample'), signature.sublist(0, 63)),
        isFalse,
      );
      // A key of the wrong kind verifies nothing.
      expect(
        verifies(utf8.encode('sample'), signature, key: _rsaPublic),
        isFalse,
      );
      expect(
        TomXmlSignatureVerifier.verifySignatureValue(
          TomXmlDsig.rsaSha256,
          vectorPublic,
          utf8.encode('sample'),
          signature,
        ),
        isFalse,
      );
    });

    test('signs and verifies an enveloped signature with an EC key', () {
      final document = _signed(_authnRequest(), _ecKey);
      final method = document.rootElement
          .findAllElements(
            'SignatureMethod',
            namespaceUri: TomXmlDsig.namespace,
          )
          .single;
      expect(method.getAttribute('Algorithm'), TomXmlDsig.ecdsaSha256);
      _verify(_roundTrip(document), [_rsaPublic, _ecPublic]);
      expect(
        () => _verify(_roundTrip(document), [_rsaPublic]),
        _refusedWith('saml.signature.invalid'),
      );
    });

    test('an RSA key still signs RSA-SHA256', () {
      final document = _signed(_authnRequest(), _rsaKey);
      final method = document.rootElement
          .findAllElements(
            'SignatureMethod',
            namespaceUri: TomXmlDsig.namespace,
          )
          .single;
      expect(method.getAttribute('Algorithm'), TomXmlDsig.rsaSha256);
      _verify(_roundTrip(document), [_ecPublic, _rsaPublic]);
    });

    test('a key on another curve does not sign', () {
      final p384 = pc.ECPrivateKey(
        BigInt.from(7),
        pc.ECDomainParameters('secp384r1'),
      );
      expect(
        () => TomXmlSignatureVerifier.signatureAlgorithmOf(p384),
        throwsArgumentError,
      );
    });

    test('a certificate gives an RSA key or an EC key on P-256', () {
      expect(_rsaPublic, isA<pc.RSAPublicKey>());
      expect(_ecPublic, isA<pc.ECPublicKey>());
      expect(
        () => TomSamlCertificates.verificationKeyOf('x', 'not a certificate'),
        _refusedWith('saml.config.unreadable_certificate'),
      );
    });
  });

  group('TomSamlXml.parse', () {
    String b64(String xml) => base64.encode(utf8.encode(xml));
    String deflated(List<int> bytes) =>
        base64.encode(ZLibCodec(raw: true).encode(bytes));

    test('reads a POST-binding and a Redirect-binding request', () {
      final post = TomSamlXml.parse(
        b64(_authnRequest()),
        kind: TomSamlMessageKind.request,
        roots: const {'AuthnRequest'},
      );
      expect(post.rootElement.getAttribute('ID'), '_r1');
      final redirect = TomSamlXml.parse(
        deflated(utf8.encode(_authnRequest(id: '_r2'))),
        kind: TomSamlMessageKind.request,
        deflated: true,
        roots: const {'AuthnRequest'},
      );
      expect(redirect.rootElement.getAttribute('ID'), '_r2');
    });

    test('normalises line ends before anything is canonicalised', () {
      final document = TomSamlXml.parse(
        b64(_authnRequest().replaceFirst('<saml:Issuer>', '\r\n<saml:Issuer>')),
        kind: TomSamlMessageKind.request,
      );
      expect(document.toXmlString(), isNot(contains('\r')));
    });

    test('refuses a document type', () {
      expect(
        () => TomSamlXml.parse(
          b64('<!DOCTYPE samlp:AuthnRequest>${_authnRequest()}'),
          kind: TomSamlMessageKind.request,
        ),
        _refusedWith('saml.request.doctype'),
      );
    });

    test('refuses an external entity (XXE)', () {
      final xxe =
          '<?xml version="1.0"?>'
          '<!DOCTYPE r [<!ENTITY xxe SYSTEM "file:///etc/passwd">]>'
          '${_authnRequest(issuer: '&xxe;')}';
      expect(
        () => TomSamlXml.parse(b64(xxe), kind: TomSamlMessageKind.request),
        _refusedWith('saml.request.doctype'),
      );
      expect(
        () => TomSamlXml.parse(
          deflated(utf8.encode(xxe)),
          kind: TomSamlMessageKind.request,
          deflated: true,
        ),
        _refusedWith('saml.request.doctype'),
      );
    });

    test('refuses an entity declaration outside a document type', () {
      expect(
        () => TomSamlXml.parse(
          b64('<!ENTITY a "b">${_authnRequest()}'),
          kind: TomSamlMessageKind.request,
        ),
        _refusedWith('saml.request.doctype'),
      );
    });

    test('refuses a DEFLATE bomb before holding its output', () {
      // 64 MiB of zeros deflate to about 64 KiB, well under the limit.
      final bomb = deflated(Uint8List(64 * 1024 * 1024));
      expect(bomb.length, lessThan(TomSamlXml.maxMessageBytes));
      expect(
        () => TomSamlXml.parse(
          bomb,
          kind: TomSamlMessageKind.request,
          deflated: true,
        ),
        throwsA(
          isA<TomSamlException>()
              .having((e) => e.key, 'key', 'saml.request.malformed')
              .having(
                (e) => e.defaultUserMessage,
                'message',
                contains('inflates to more than'),
              ),
        ),
      );
    });

    test('refuses what is not base64, DEFLATE, UTF-8 or XML', () {
      void refused(String encoded, {bool deflate = false}) => expect(
        () => TomSamlXml.parse(
          encoded,
          kind: TomSamlMessageKind.request,
          deflated: deflate,
        ),
        _refusedWith('saml.request.malformed'),
      );
      refused('%%%');
      refused(b64('not deflate at all'), deflate: true);
      refused(base64.encode([0xff, 0xfe, 0x3c, 0x00]));
      refused(b64('<samlp:AuthnRequest'));
      refused(
        b64('<?xml version="1.0" encoding="ISO-8859-1"?>${_authnRequest()}'),
      );
      refused(base64.encode(Uint8List(TomSamlXml.maxMessageBytes + 1)));
    });

    test('refuses a root element not asked for', () {
      expect(
        () => TomSamlXml.parse(
          b64(_authnRequest()),
          kind: TomSamlMessageKind.request,
          roots: const {'LogoutRequest'},
        ),
        _refusedWith('saml.request.malformed'),
      );
      expect(
        () => TomSamlXml.parse(
          b64(_authnRequest().replaceAll(_protocol, 'urn:example:other')),
          kind: TomSamlMessageKind.request,
          roots: const {'AuthnRequest'},
        ),
        _refusedWith('saml.request.malformed'),
      );
    });

    test('a response is refused under the response keys', () {
      expect(
        () => TomSamlXml.parse(
          b64('<!DOCTYPE x><x/>'),
          kind: TomSamlMessageKind.response,
        ),
        _refusedWith('saml.response.doctype'),
      );
      expect(
        () => TomSamlXml.parse('%%%', kind: TomSamlMessageKind.response),
        _refusedWith('saml.response.malformed'),
      );
    });
  });

  group('TomSamlRedirectBinding', () {
    String query({pc.PrivateKey? key, String? relayState = 'state-1'}) =>
        TomSamlRedirectBinding.encode(
          _authnRequest(),
          kind: TomSamlMessageKind.request,
          relayState: relayState,
          signingKey: key,
        );

    test('a signed query verifies, with RSA and with ECDSA', () {
      TomSamlRedirectBinding.verifySignature(query(key: _rsaKey), [_rsaPublic]);
      TomSamlRedirectBinding.verifySignature(query(key: _ecKey), [
        _rsaPublic,
        _ecPublic,
      ]);
      TomSamlRedirectBinding.verifySignature(
        query(key: _ecKey, relayState: null),
        [_ecPublic],
      );
      expect(
        TomSamlRedirectBinding.parameter(query(key: _ecKey), 'SigAlg'),
        TomXmlDsig.ecdsaSha256,
      );
    });

    test('reads the message the query carries', () {
      final signed = query(key: _rsaKey);
      expect(TomSamlRedirectBinding.isSigned(signed), isTrue);
      expect(TomSamlRedirectBinding.isSigned(query()), isFalse);
      final document = TomSamlRedirectBinding.read(
        signed,
        kind: TomSamlMessageKind.request,
        roots: const {'AuthnRequest'},
      );
      expect(document.rootElement.getAttribute('ID'), '_r1');
      expect(TomSamlRedirectBinding.parameter(signed, 'RelayState'), 'state-1');
    });

    test('the parameters may stand in any order in the received query', () {
      final parts = query(key: _rsaKey).split('&');
      TomSamlRedirectBinding.verifySignature(parts.reversed.join('&'), [
        _rsaPublic,
      ]);
    });

    test('a re-encoded parameter does not verify', () {
      final signed = query(key: _rsaKey);
      final message = signed.split('&').first;
      final escape = RegExp('%[0-9A-F]{2}').firstMatch(message)!.group(0)!;
      final reencoded = signed.replaceFirst(escape, escape.toLowerCase());
      // The decoded request is the same; the octets the sender signed are not.
      expect(
        Uri.decodeQueryComponent(reencoded.split('&').first),
        Uri.decodeQueryComponent(message),
      );
      expect(
        () => TomSamlRedirectBinding.verifySignature(reencoded, [_rsaPublic]),
        _refusedWith('saml.signature.invalid'),
      );
    });

    test(
      'a signature over the parameters in another order does not verify',
      () {
        final unsigned = query();
        final parts = unsigned.split('&');
        final algorithm =
            'SigAlg=${Uri.encodeQueryComponent(TomXmlDsig.rsaSha256)}';
        final reordered = [algorithm, ...parts].join('&');
        final signature = TomXmlSignatureVerifier.signRsa(
          TomXmlDsig.rsaSha256,
          _rsaKey,
          utf8.encode(reordered),
        );
        final sent =
            '$unsigned&$algorithm'
            '&Signature=${Uri.encodeQueryComponent(base64.encode(signature))}';
        expect(
          () => TomSamlRedirectBinding.verifySignature(sent, [_rsaPublic]),
          _refusedWith('saml.signature.invalid'),
        );
      },
    );

    test('a SigAlg outside the profile is refused', () {
      for (final algorithm in [
        'http://www.w3.org/2000/09/xmldsig#rsa-sha1',
        TomXmlDsig.rsaSha512,
        'http://www.w3.org/2001/04/xmldsig-more#ecdsa-sha1',
      ]) {
        final signed = query(key: _rsaKey).replaceFirst(
          Uri.encodeQueryComponent(TomXmlDsig.rsaSha256),
          Uri.encodeQueryComponent(algorithm),
        );
        expect(
          () => TomSamlRedirectBinding.verifySignature(signed, [_rsaPublic]),
          _refusedWith('saml.signature.unsupported_algorithm'),
          reason: algorithm,
        );
      }
    });

    test('an unsigned query, a key not trusted, a broken signature', () {
      expect(
        () => TomSamlRedirectBinding.verifySignature(query(), [_rsaPublic]),
        _refusedWith('saml.signature.missing'),
      );
      final signed = query(key: _rsaKey);
      expect(
        () => TomSamlRedirectBinding.verifySignature(
          signed.substring(0, signed.indexOf('&Signature=')),
          [_rsaPublic],
        ),
        _refusedWith('saml.signature.missing'),
      );
      expect(
        () => TomSamlRedirectBinding.verifySignature(signed, [_otherPublic]),
        _refusedWith('saml.signature.invalid'),
      );
      expect(
        () => TomSamlRedirectBinding.verifySignature(signed, const []),
        _refusedWith('saml.signature.invalid'),
      );
      expect(
        () => TomSamlRedirectBinding.verifySignature(
          '${signed.substring(0, signed.indexOf('&Signature='))}'
          '&Signature=%25%25not-base64',
          [_rsaPublic],
        ),
        _refusedWith('saml.signature.malformed'),
      );
    });

    test('a changed RelayState does not verify', () {
      final signed = query(key: _rsaKey);
      expect(
        () => TomSamlRedirectBinding.verifySignature(
          signed.replaceFirst('RelayState=state-1', 'RelayState=state-2'),
          [_rsaPublic],
        ),
        _refusedWith('saml.signature.invalid'),
      );
    });

    test('a parameter twice, no message, or two messages', () {
      final signed = query(key: _rsaKey);
      expect(
        () => TomSamlRedirectBinding.verifySignature(
          '$signed&RelayState=other',
          [_rsaPublic],
        ),
        _refusedWith('saml.redirect.malformed'),
      );
      expect(
        () => TomSamlRedirectBinding.verifySignature(
          signed.replaceFirst('SAMLRequest=', 'Other='),
          [_rsaPublic],
        ),
        _refusedWith('saml.redirect.malformed'),
      );
      expect(
        () => TomSamlRedirectBinding.verifySignature('$signed&SAMLResponse=x', [
          _rsaPublic,
        ]),
        _refusedWith('saml.redirect.malformed'),
      );
      expect(
        () => TomSamlRedirectBinding.read(
          'RelayState=x',
          kind: TomSamlMessageKind.request,
        ),
        _refusedWith('saml.redirect.malformed'),
      );
      expect(
        () => TomSamlRedirectBinding.parameter('RelayState=%zz', 'RelayState'),
        _refusedWith('saml.redirect.malformed'),
      );
    });
  });

  group('POST-binding requests: the wrapping corpus', () {
    test('a signed AuthnRequest verifies after the round trip', () {
      _verify(_roundTrip(_signed(_authnRequest(), _rsaKey)), [_rsaPublic]);
    });

    test('a signed LogoutRequest and LogoutResponse verify', () {
      final logoutRequest = _signed(
        '<samlp:LogoutRequest xmlns:samlp="$_protocol" '
        'xmlns:saml="$_assertion" ID="_l1" Version="2.0" '
        'IssueInstant="2027-01-02T09:00:00Z">'
        '<saml:Issuer>$_spEntityId</saml:Issuer>'
        '<saml:NameID>alice</saml:NameID>'
        '</samlp:LogoutRequest>',
        _ecKey,
      );
      _verify(_roundTrip(logoutRequest), [_ecPublic]);
      final logoutResponse = _signed(
        '<samlp:LogoutResponse xmlns:samlp="$_protocol" '
        'xmlns:saml="$_assertion" ID="_l2" InResponseTo="_l1" Version="2.0" '
        'IssueInstant="2027-01-02T09:00:00Z">'
        '<saml:Issuer>$_spEntityId</saml:Issuer>'
        '<samlp:Status><samlp:StatusCode '
        'Value="urn:oasis:names:tc:SAML:2.0:status:Success"/></samlp:Status>'
        '</samlp:LogoutResponse>',
        _rsaKey,
      );
      _verify(
        TomSamlXml.parse(
          base64.encode(utf8.encode(logoutResponse.toXmlString())),
          kind: TomSamlMessageKind.response,
          roots: const {'LogoutResponse'},
        ),
        [_rsaPublic],
      );
    });

    test('W1 an unsigned request is refused', () {
      expect(
        () => _verify(_roundTrip(XmlDocument.parse(_authnRequest())), [
          _rsaPublic,
        ]),
        _refusedWith('saml.signature.missing'),
      );
    });

    test('W2 the signed request moved under Extensions of a forged one', () {
      final original = _signed(_authnRequest(), _rsaKey).rootElement;
      final forged = XmlDocument.parse(
        _authnRequest(id: '_forged', issuer: 'https://evil.example.test'),
      );
      forged.rootElement.children.insert(
        1,
        XmlElement(XmlName('samlp:Extensions'), [], [original.copy()]),
      );
      expect(
        () => _verify(_roundTrip(forged), [_rsaPublic]),
        _refusedWith('saml.signature.missing'),
      );
    });

    test('W3 a second, unsigned request carrying the original signature', () {
      final original = _signed(_authnRequest(), _rsaKey).rootElement;
      final signature = TomXmlSignatureVerifier.signatureOf(original)!.copy();
      final unsignedOriginal = original.copy();
      TomXmlSignatureVerifier.signatureOf(unsignedOriginal)!.remove();
      signature.children.add(
        XmlElement(XmlName('ds:Object'), [], [original.copy()]),
      );
      final forged = XmlDocument.parse(
        _authnRequest(id: '_forged', issuer: 'https://evil.example.test'),
      );
      forged.rootElement.children.insert(1, signature);
      expect(
        () => _verify(_roundTrip(forged), [_rsaPublic]),
        _refusedWith('saml.signature.wrong_reference'),
      );
    });

    test('W4 a duplicated ID', () {
      final original = _signed(_authnRequest(), _rsaKey).rootElement;
      final forged = XmlDocument.parse(
        _authnRequest(issuer: 'https://evil.example.test'),
      );
      // The forged root takes the original's ID and its signature; the
      // original, untouched, rides along under Extensions.
      forged.rootElement.children.insert(
        1,
        TomXmlSignatureVerifier.signatureOf(original)!.copy(),
      );
      forged.rootElement.children.insert(
        2,
        XmlElement(XmlName('samlp:Extensions'), [], [original.copy()]),
      );
      expect(
        () => _verify(_roundTrip(forged), [_rsaPublic]),
        _refusedWith('saml.signature.wrong_reference'),
      );
    });

    test('W5 a comment injected into the Issuer reads as signed', () {
      final document = _signed(
        _authnRequest(issuer: 'https://sp.example.test.evil.example'),
        _rsaKey,
      );
      final issuer = _child(document.rootElement, 'Issuer');
      issuer.children
        ..clear()
        ..addAll([
          XmlText('https://sp.example.test'),
          XmlComment(''),
          XmlText('.evil.example'),
        ]);
      final read = _roundTrip(document);
      // The comment is not part of the canonical form: the signature holds,
      // and the value read is the whole value that was signed.
      _verify(read, [_rsaPublic]);
      expect(
        _child(read.rootElement, 'Issuer').innerText,
        'https://sp.example.test.evil.example',
      );
    });

    test('W6 a comment injected and the Issuer changed', () {
      final document = _signed(_authnRequest(), _rsaKey);
      final issuer = _child(document.rootElement, 'Issuer');
      issuer.children
        ..clear()
        ..addAll([
          XmlText('https://evil.example.test'),
          XmlComment(_spEntityId),
        ]);
      expect(
        () => _verify(_roundTrip(document), [_rsaPublic]),
        _refusedWith('saml.signature.digest_mismatch'),
      );
    });

    test('W7 a reference to another ID', () {
      final document = XmlDocument.parse(_authnRequest());
      final policy = _child(document.rootElement, 'NameIDPolicy')
        ..setAttribute('ID', '_policy');
      TomXmlSignatureVerifier.signEnveloped(policy, _rsaKey);
      // The signature moves up beside the root's children, still naming the
      // policy's ID.
      final signature = TomXmlSignatureVerifier.signatureOf(policy)!..remove();
      document.rootElement.children.insert(1, signature);
      expect(
        () => _verify(_roundTrip(document), [_rsaPublic]),
        _refusedWith('saml.signature.wrong_reference'),
      );
    });

    test('W8 a key not trusted', () {
      expect(
        () => _verify(_roundTrip(_signed(_authnRequest(), _rsaKey)), [
          _otherPublic,
          _ecPublic,
        ]),
        _refusedWith('saml.signature.invalid'),
      );
    });

    test('W9 the signature below its element', () {
      final document = _signed(_authnRequest(), _rsaKey);
      final signature = TomXmlSignatureVerifier.signatureOf(
        document.rootElement,
      )!..remove();
      document.rootElement.children.add(
        XmlElement(XmlName('samlp:Extensions'), [], [signature]),
      );
      expect(
        () => _verify(_roundTrip(document), [_rsaPublic]),
        _refusedWith('saml.signature.missing'),
      );
    });

    test('W10 a SHA-1 signature is refused', () {
      final document = _signed(_authnRequest(), _rsaKey);
      document.rootElement
          .findAllElements(
            'SignatureMethod',
            namespaceUri: TomXmlDsig.namespace,
          )
          .single
          .setAttribute(
            'Algorithm',
            'http://www.w3.org/2000/09/xmldsig#rsa-sha1',
          );
      expect(
        () => _verify(_roundTrip(document), [_rsaPublic]),
        _refusedWith('saml.signature.unsupported_algorithm'),
      );
    });
  });
}
