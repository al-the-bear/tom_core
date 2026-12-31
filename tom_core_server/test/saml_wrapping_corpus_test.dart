/// The XML signature-wrapping corpus: every known way of keeping a validly
/// signed SAML element where a verifier finds it while a forged one is read,
/// run against [TomSamlResponseValidator].
///
/// The forgery in every case names `mallory` where the identity provider
/// signed `alice`. A case passes when the response is refused, or — for the
/// tricks that leave the signed content intact (comments, foreign
/// namespaces) — when the identity read is exactly the one that was signed.
/// No case may ever yield `mallory`.
///
/// | Case | Wrapping |
/// | ---- | -------- |
/// | XSW1 | Response signed: a forged response becomes the root, carrying the original signature, the original response inside the signature. |
/// | XSW2 | Response signed: as XSW1, the original response a sibling before the signature (detached). |
/// | XSW3 | Assertion signed: a forged assertion inserted before the signed one. |
/// | XSW4 | Assertion signed: a forged assertion wraps the signed one. |
/// | XSW5 | Assertion signed: the signed assertion changed in place, an unchanged copy without signature added to the response. |
/// | XSW6 | Assertion signed: the changed assertion keeps the signature, the original (with its signature) inside that signature. |
/// | XSW7 | Assertion signed: the signed assertion moved into `Extensions`, a forged one in its place. |
/// | XSW8 | Assertion signed: the changed assertion keeps the signature, the original without its signature in the signature's `Object`. |
///
/// Then the namespace tricks (a forged assertion under the assertion prefix in
/// another namespace, or unprefixed in the real one), comments splitting a
/// signed value, `ID` spelt otherwise, references naming the whole document or
/// two elements, a signature below its element instead of beside, a key the
/// document itself names, and a document type.
///
/// The file carries no tag, so it runs in every `testkit :test` — the suite
/// run before every release.
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:xml/xml.dart';

import 'fixtures/saml_test_idp.dart';

const _acsUrl = 'https://app.example.test/saml/acs';
const _spEntityId = 'https://app.example.test/saml';
const _requestId = '_req1';

final _now = DateTime.utc(2026, 10, 13, 9, 30);
final _idp = SamlTestIdp();

TomSamlProviderConfig _provider({bool requireSignedAssertion = false}) =>
    TomSamlProviderConfig.fromMap('corporate', {
      'issuer': 'https://idp.example.test/saml',
      'ssoUrl': 'https://idp.example.test/saml/sso',
      'idpCertificates': [samlFixture('idp_cert.pem')],
      'spEntityId': _spEntityId,
      'acsUrl': _acsUrl,
      'redirectUri': 'https://app.example.test/sso/callback',
      'usernameAttribute': 'email',
      'requireSignedAssertion': requireSignedAssertion,
    });

/// A response to [_requestId] naming [nameId], signed as asked.
XmlDocument _response({
  bool signResponse = false,
  bool signAssertion = false,
  String nameId = 'alice',
  String email = 'alice@example.test',
}) {
  final document = _idp.response(
    requestId: _requestId,
    acsUrl: _acsUrl,
    audience: _spEntityId,
    now: _now,
    nameId: nameId,
    attributes: {
      'email': [email],
    },
  );
  if (signAssertion) _idp.sign(SamlTestIdp.assertionOf(document));
  if (signResponse) _idp.sign(SamlTestIdp.responseOf(document));
  return document;
}

/// [assertion] made to name `mallory`.
XmlElement _forge(XmlElement assertion) {
  for (final nameId in assertion.findAllElements(
    'NameID',
    namespaceUri: TomSamlNames.assertion,
  )) {
    nameId.innerText = 'mallory';
  }
  for (final value in assertion.findAllElements(
    'AttributeValue',
    namespaceUri: TomSamlNames.assertion,
  )) {
    value.innerText = 'mallory@evil.test';
  }
  return assertion;
}

/// The direct `ds:Signature` child of [element].
XmlElement _signatureOf(XmlElement element) =>
    TomXmlSignatureVerifier.signatureOf(element)!;

/// [element] without its direct signature.
XmlElement _withoutSignature(XmlElement element) {
  TomXmlSignatureVerifier.signatureOf(element)?.remove();
  return element;
}

/// A `ds:Object` holding [content].
XmlElement _dsObject(XmlElement content) =>
    XmlElement(XmlName.parts('Object', prefix: 'ds'), [], [content]);

/// A `samlp:Extensions` holding [content].
XmlElement _extensions(XmlElement content) =>
    XmlElement(XmlName.parts('Extensions', prefix: 'samlp'), [], [content]);

/// [document] serialised and parsed again, as a sender delivers it.
XmlDocument _reparsed(XmlDocument document) =>
    XmlDocument.parse(document.toXmlString());

/// The identity [document] yields, or the key it is refused with.
Object _outcome(
  XmlDocument document, {
  bool requireSignedAssertion = false,
  String? raw,
}) {
  try {
    return TomSamlResponseValidator(
      _provider(requireSignedAssertion: requireSignedAssertion),
    ).validate(
      raw ?? SamlTestIdp.encode(document),
      requestId: _requestId,
      now: _now,
    );
  } on TomSamlException catch (error) {
    return error.key;
  }
}

/// Expects [document] refused, with one of [keys] when given.
void _expectRefused(
  XmlDocument document, {
  Set<String>? keys,
  bool requireSignedAssertion = false,
  String? raw,
}) {
  final outcome = _outcome(
    document,
    requireSignedAssertion: requireSignedAssertion,
    raw: raw,
  );
  expect(
    outcome,
    isA<String>(),
    reason: outcome is TomExternalIdentity
        ? 'accepted as ${outcome.subject}'
        : null,
  );
  if (keys != null) expect(keys, contains(outcome));
}

/// Expects [document] accepted as exactly [subject] with [email], or refused —
/// never as anyone else.
void _expectSignedIdentityOrRefused(
  XmlDocument document, {
  required String subject,
  required String email,
}) {
  final outcome = _outcome(document);
  if (outcome is String) return;
  final identity = outcome as TomExternalIdentity;
  expect(identity.subject, subject);
  expect(identity.username, email);
  expect(jsonEncode(identity.claims), isNot(contains('mallory')));
}

void main() {
  test('the unwrapped responses the corpus starts from are accepted', () {
    for (final document in [
      _response(signResponse: true),
      _response(signAssertion: true),
      _response(signResponse: true, signAssertion: true),
    ]) {
      final identity = _outcome(_reparsed(document)) as TomExternalIdentity;
      expect(identity.subject, 'alice');
    }
  });

  group('response signed, wrapped', () {
    test('XSW1: a forged response carrying the original signature, the '
        'original response inside it', () {
      final original = _response(signResponse: true).rootElement;
      final signature = _signatureOf(original);
      final evil = _withoutSignature(original.copy())
        ..setAttribute('ID', '_evil');
      _forge(SamlTestIdp.assertionOf(XmlDocument([evil])));
      final moved = signature.copy();
      final inner = _withoutSignature(original.copy());
      moved.children.add(_dsObject(inner));
      final issuer = evil.childElements.first;
      evil.children.insert(evil.children.indexOf(issuer) + 1, moved);
      final document = XmlDocument([evil.copy()]);
      _expectRefused(
        _reparsed(document),
        keys: {'saml.signature.wrong_reference'},
      );
    });

    test('XSW2: as XSW1, the original response a sibling before the '
        'signature', () {
      final original = _response(signResponse: true).rootElement;
      final signature = _signatureOf(original);
      final evil = _withoutSignature(original.copy())
        ..setAttribute('ID', '_evil');
      _forge(SamlTestIdp.assertionOf(XmlDocument([evil])));
      final issuer = evil.childElements.first;
      final at = evil.children.indexOf(issuer) + 1;
      evil.children.insert(at, _withoutSignature(original.copy()));
      evil.children.insert(at + 1, signature.copy());
      _expectRefused(
        _reparsed(XmlDocument([evil.copy()])),
        keys: {
          'saml.signature.wrong_reference',
          'saml.response.assertion_count',
        },
      );
    });

    test('the forged response keeps the original ID, the original inside '
        'the signature', () {
      final original = _response(signResponse: true).rootElement;
      final evil = original.copy();
      _forge(SamlTestIdp.assertionOf(XmlDocument([evil])));
      _signatureOf(
        evil,
      ).children.add(_dsObject(_withoutSignature(original.copy())));
      _expectRefused(
        _reparsed(XmlDocument([evil.copy()])),
        keys: {
          'saml.signature.wrong_reference',
          'saml.signature.digest_mismatch',
        },
      );
    });

    test('both signed: the whole signed response wrapped in a forged one', () {
      final original = _response(
        signResponse: true,
        signAssertion: true,
      ).rootElement;
      final evil = _withoutSignature(original.copy())
        ..setAttribute('ID', '_evil');
      final evilAssertion = _withoutSignature(
        SamlTestIdp.assertionOf(XmlDocument([evil])),
      );
      _forge(evilAssertion);
      final moved = _signatureOf(original).copy();
      moved.children.add(_dsObject(_withoutSignature(original.copy())));
      evil.children.insert(1, moved);
      _expectRefused(
        _reparsed(XmlDocument([evil.copy()])),
        keys: {'saml.signature.wrong_reference'},
      );
    });
  });

  group('assertion signed, wrapped', () {
    test('XSW3: a forged assertion before the signed one', () {
      final document = _response(signAssertion: true);
      final signed = SamlTestIdp.assertionOf(document);
      final evil = _forge(_withoutSignature(signed.copy()))
        ..setAttribute('ID', '_evil');
      document.rootElement.children.insert(
        document.rootElement.children.indexOf(signed),
        evil,
      );
      _expectRefused(
        _reparsed(document),
        keys: {'saml.response.assertion_count'},
      );
    });

    test('XSW4: a forged assertion wrapping the signed one', () {
      final document = _response(signAssertion: true);
      final signed = SamlTestIdp.assertionOf(document);
      final evil = _forge(_withoutSignature(signed.copy()))
        ..setAttribute('ID', '_evil');
      final at = document.rootElement.children.indexOf(signed);
      signed.remove();
      evil.children.add(signed);
      document.rootElement.children.insert(at, evil);
      _expectRefused(_reparsed(document), keys: {'saml.signature.missing'});
    });

    test('XSW5: the signed assertion changed in place, an unchanged unsigned '
        'copy in the response', () {
      final document = _response(signAssertion: true);
      final signed = SamlTestIdp.assertionOf(document);
      final copy = _withoutSignature(signed.copy());
      _forge(signed);
      document.rootElement.children.add(_extensions(copy));
      _expectRefused(
        _reparsed(document),
        keys: {
          'saml.signature.wrong_reference',
          'saml.signature.digest_mismatch',
        },
      );
    });

    test('XSW5, the copy a second assertion of the response', () {
      final document = _response(signAssertion: true);
      final signed = SamlTestIdp.assertionOf(document);
      final copy = _withoutSignature(signed.copy());
      _forge(signed);
      document.rootElement.children.add(copy);
      _expectRefused(
        _reparsed(document),
        keys: {'saml.response.assertion_count'},
      );
    });

    test('XSW6: the changed assertion keeps the signature, the original with '
        'its signature inside it', () {
      final document = _response(signAssertion: true);
      final signed = SamlTestIdp.assertionOf(document);
      final original = signed.copy();
      _forge(signed);
      _signatureOf(signed).children.add(_dsObject(original));
      _expectRefused(
        _reparsed(document),
        keys: {
          'saml.signature.wrong_reference',
          'saml.signature.digest_mismatch',
        },
      );
    });

    test('XSW7: the signed assertion moved into Extensions, a forged one in '
        'its place', () {
      final document = _response(signAssertion: true);
      final signed = SamlTestIdp.assertionOf(document);
      final evil = _forge(_withoutSignature(signed.copy()));
      final at = document.rootElement.children.indexOf(signed);
      signed.remove();
      document.rootElement.children.insert(at, _extensions(signed));
      document.rootElement.children.add(evil);
      _expectRefused(
        _reparsed(document),
        keys: {'saml.signature.missing', 'saml.signature.wrong_reference'},
      );
    });

    test('XSW8: the changed assertion keeps the signature, the original '
        'without its signature in the signature\'s Object', () {
      final document = _response(signAssertion: true);
      final signed = SamlTestIdp.assertionOf(document);
      final original = _withoutSignature(signed.copy());
      _forge(signed);
      _signatureOf(signed).children.add(_dsObject(original));
      _expectRefused(
        _reparsed(document),
        keys: {
          'saml.signature.wrong_reference',
          'saml.signature.digest_mismatch',
        },
      );
    });

    test('the signature moved below the forged assertion\'s subject', () {
      final document = _response(signAssertion: true);
      final signed = SamlTestIdp.assertionOf(document);
      final signature = _signatureOf(signed)..remove();
      _forge(signed);
      signed
          .findElements('Subject', namespaceUri: TomSamlNames.assertion)
          .single
          .children
          .add(signature);
      _expectRefused(_reparsed(document), keys: {'saml.signature.missing'});
    });

    test('with a signed assertion required, a signed response around a '
        'forged unsigned assertion is refused', () {
      final document = _response();
      _forge(SamlTestIdp.assertionOf(document));
      _idp.sign(document.rootElement);
      _expectRefused(
        _reparsed(document),
        requireSignedAssertion: true,
        keys: {'saml.assertion.unsigned'},
      );
    });
  });

  group('namespace tricks', () {
    test('a forged assertion under the assertion prefix bound to another '
        'namespace is not read', () {
      final document = _response(signAssertion: true);
      final signed = SamlTestIdp.assertionOf(document);
      final evil = XmlDocument.parse(
        '<saml:Assertion xmlns:saml="urn:evil:assertion" ID="_evil">'
        '<saml:Subject><saml:NameID>mallory</saml:NameID></saml:Subject>'
        '</saml:Assertion>',
      ).rootElement.copy();
      document.rootElement.children.insert(
        document.rootElement.children.indexOf(signed),
        evil,
      );
      _expectSignedIdentityOrRefused(
        _reparsed(document),
        subject: 'alice',
        email: 'alice@example.test',
      );
    });

    test('a forged unprefixed assertion in the real namespace is counted', () {
      final document = _response(signAssertion: true);
      final evil = XmlDocument.parse(
        '<Assertion xmlns="${TomSamlNames.assertion}" ID="_evil" '
        'Version="2.0"><Subject><NameID>mallory</NameID></Subject>'
        '</Assertion>',
      ).rootElement.copy();
      document.rootElement.children.add(evil);
      _expectRefused(
        _reparsed(document),
        keys: {'saml.response.assertion_count'},
      );
    });

    test('the signed assertion under a redefined prefix still verifies '
        'only as signed', () {
      // The assertion prefix redeclared on the Subject to another namespace:
      // the NameID below it is no longer an assertion NameID.
      final document = _response(signAssertion: true);
      final xml = document.toXmlString().replaceFirst(
        '<saml:Subject>',
        '<saml:Subject><saml:NameID xmlns:saml="urn:evil">mallory'
            '</saml:NameID>',
      );
      _expectRefused(
        XmlDocument.parse(xml),
        keys: {'saml.signature.digest_mismatch'},
      );
    });
  });

  group('comments', () {
    test('a comment splitting the signed NameID does not truncate it', () {
      // The attack on readers that take the first text node: the provider
      // signed `alice@example.test.evil.test` (a user's own address at an
      // attacker's domain); a comment inserted after `alice@example.test`
      // leaves the signature valid (canonicalization drops comments).
      const signedName = 'alice@example.test.evil.test';
      final document = _response(
        signAssertion: true,
        nameId: signedName,
        email: signedName,
      );
      final xml = document
          .toXmlString()
          .replaceFirst(
            '>$signedName</saml:NameID>',
            '>alice@example.test<!---->.evil.test</saml:NameID>',
          )
          .replaceFirst(
            '>$signedName</saml:AttributeValue>',
            '>alice@example.test<!---->.evil.test</saml:AttributeValue>',
          );
      expect(xml, contains('<!---->'));
      final outcome = _outcome(XmlDocument.parse(xml));
      expect(outcome, isA<TomExternalIdentity>());
      final identity = outcome as TomExternalIdentity;
      expect(identity.subject, signedName);
      expect(identity.username, signedName);
    });

    test('a comment inserted anywhere in a signed response keeps it '
        'verifiable and unchanged', () {
      final document = _response(signResponse: true);
      final xml = document.toXmlString().replaceFirst(
        '<saml:Subject>',
        '<saml:Subject><!-- <saml:NameID>mallory</saml:NameID> -->',
      );
      final identity = _outcome(XmlDocument.parse(xml)) as TomExternalIdentity;
      expect(identity.subject, 'alice');
    });
  });

  group('identifiers and references', () {
    test('the forged assertion carrying the signature under Id instead of '
        'ID, the original in Extensions', () {
      final document = _response(signAssertion: true);
      final signed = SamlTestIdp.assertionOf(document);
      final id = signed.getAttribute('ID')!;
      final evil = _forge(signed.copy())
        ..removeAttribute('ID')
        ..setAttribute('Id', id);
      final at = document.rootElement.children.indexOf(signed);
      signed.remove();
      document.rootElement.children
        ..insert(at, evil)
        ..add(_extensions(signed));
      _expectRefused(
        _reparsed(document),
        keys: {'saml.signature.wrong_reference'},
      );
    });

    test('the same under xml:id', () {
      final document = _response(signAssertion: true);
      final signed = SamlTestIdp.assertionOf(document);
      final id = signed.getAttribute('ID')!;
      final evil = _forge(signed.copy())..removeAttribute('ID');
      evil.attributes.add(XmlAttribute(XmlName.parts('id', prefix: 'xml'), id));
      final at = document.rootElement.children.indexOf(signed);
      signed.remove();
      document.rootElement.children
        ..insert(at, evil)
        ..add(_extensions(signed));
      _expectRefused(
        _reparsed(document),
        keys: {'saml.signature.wrong_reference'},
      );
    });

    test('a reference naming the whole document', () {
      final document = _response(signResponse: true);
      _forge(SamlTestIdp.assertionOf(document));
      _signatureOf(document.rootElement)
          .findAllElements('Reference', namespaceUri: TomXmlDsig.namespace)
          .single
          .setAttribute('URI', '');
      _expectRefused(
        _reparsed(document),
        keys: {'saml.signature.wrong_reference'},
      );
    });

    test('a reference by XPointer', () {
      final document = _response(signResponse: true);
      final id = document.rootElement.getAttribute('ID');
      _signatureOf(document.rootElement)
          .findAllElements('Reference', namespaceUri: TomXmlDsig.namespace)
          .single
          .setAttribute('URI', "#xpointer(id('$id'))");
      _expectRefused(
        _reparsed(document),
        keys: {'saml.signature.wrong_reference'},
      );
    });

    test('a second reference beside the signed one', () {
      final document = _response(signResponse: true);
      final signedInfo = _signatureOf(
        document.rootElement,
      ).findElements('SignedInfo', namespaceUri: TomXmlDsig.namespace).single;
      final reference = signedInfo
          .findElements('Reference', namespaceUri: TomXmlDsig.namespace)
          .single;
      signedInfo.children.add(reference.copy()..setAttribute('URI', '#_evil'));
      _expectRefused(
        _reparsed(document),
        keys: {'saml.signature.wrong_reference'},
      );
    });

    test('a transform outside the profile (XPath filter)', () {
      final document = _response(signResponse: true);
      final transforms = _signatureOf(document.rootElement)
          .findAllElements('Transforms', namespaceUri: TomXmlDsig.namespace)
          .single;
      transforms.children.add(
        XmlDocument.parse(
          '<ds:Transform xmlns:ds="${TomXmlDsig.namespace}" '
          'Algorithm="http://www.w3.org/2002/06/xmldsig-filter2">'
          '<XPath xmlns="http://www.w3.org/2002/06/xmldsig-filter2" '
          'Filter="subtract">//*</XPath></ds:Transform>',
        ).rootElement.copy(),
      );
      _expectRefused(
        _reparsed(document),
        keys: {'saml.signature.unsupported_algorithm'},
      );
    });
  });

  group('keys and document types', () {
    test('a forgery signed with the attacker\'s key, its certificate in '
        'KeyInfo', () {
      final document = _response();
      _forge(SamlTestIdp.assertionOf(document));
      SamlTestIdp(keyName: 'idp_other_key.pem').sign(document.rootElement);
      final certificate = samlFixture('idp_other_cert.pem')
          .replaceAll(RegExp('-----[A-Z ]+-----'), '')
          .replaceAll(RegExp(r'\s'), '');
      _signatureOf(document.rootElement).children.add(
        XmlDocument.parse(
          '<ds:KeyInfo xmlns:ds="${TomXmlDsig.namespace}"><ds:X509Data>'
          '<ds:X509Certificate>$certificate</ds:X509Certificate>'
          '</ds:X509Data></ds:KeyInfo>',
        ).rootElement.copy(),
      );
      _expectRefused(_reparsed(document), keys: {'saml.signature.invalid'});
    });

    test('a document type expanding an entity into the NameID', () {
      final document = _response(signAssertion: true);
      final xml =
          '<!DOCTYPE samlp:Response [<!ENTITY who "mallory">]>'
          '${document.toXmlString().replaceFirst('>alice</saml:NameID>', '>&who;</saml:NameID>')}';
      _expectRefused(
        document,
        raw: base64.encode(utf8.encode(xml)),
        keys: {'saml.response.doctype'},
      );
    });
  });
}
