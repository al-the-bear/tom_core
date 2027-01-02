/// XML Signature verification for SAML 2.0: Exclusive XML Canonicalization and
/// the enveloped RSA signatures identity providers put on a `Response` or an
/// `Assertion`.
///
/// ## What is accepted
///
/// Exactly the profile SAML identity providers use, and nothing wider:
///
/// | Part | Accepted |
/// | ---- | -------- |
/// | Canonicalization | Exclusive XML Canonicalization 1.0, without comments, with an optional `InclusiveNamespaces` prefix list |
/// | Signature | RSA PKCS#1 v1.5 with SHA-256 or SHA-512; ECDSA on P-256 with SHA-256 (the value the raw `r‖s` of RFC 4051 section 3.3) |
/// | Reference | exactly one, `URI="#<ID of the signed element>"` |
/// | Transforms | the enveloped-signature transform, then exclusive canonicalization |
/// | Digest | SHA-256 or SHA-512 |
///
/// SHA-1 is refused for both the signature and the digest; every identity
/// provider in use has defaulted to SHA-256 for a decade, and SHA-1 collisions
/// are practical.
///
/// ## What the verifier refuses to trust
///
/// The `KeyInfo` a signature carries is ignored. A signature verifies against
/// the identity provider's certificates *as configured*, never against a key
/// the document names — otherwise anyone could sign a response with their own
/// key and enclose it.
///
/// A signature is checked against the element it is a direct child of, and its
/// one reference must name that element's `ID`, which must be unique in the
/// document. Combined with reading the assertion only from the element that was
/// verified (`TomSamlResponseValidator` does this), it is what defeats
/// signature-wrapping: moving a validly signed element elsewhere and planting
/// an unsigned one where a careless reader looks.
///
/// ## Reading a SAML message
///
/// Every SAML message this server reads — a `Response` as service provider,
/// an `AuthnRequest`, `LogoutRequest` or `LogoutResponse` as identity
/// provider — is parsed by [TomSamlXml.parse], one hardened parse: a size
/// limit before and after inflating, UTF-8 only, no document type and no
/// entity declaration (XML external entities and entity expansion), the root
/// element checked. A signature of the HTTP-Redirect binding, which is over
/// the query string rather than the XML, is verified by
/// [TomSamlRedirectBinding.verifySignature].
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart' as pc;
import 'package:xml/xml.dart';

import '../little_things/server_exception.dart';

/// A SAML message, configuration value or signature that cannot be used.
///
/// `clientThrow` is `false` by default: what failed in a SAML response is the
/// operator's business, and telling a sender which check its forgery tripped
/// helps nobody but the sender.
class TomSamlException extends TomServerException {
  /// Creates the exception; parameters mirror [TomServerException].
  TomSamlException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.rootException,
    super.clientThrow = false,
  });
}

/// Namespace and algorithm identifiers of XML Signature.
abstract final class TomXmlDsig {
  /// The XML Signature namespace.
  static const String namespace = 'http://www.w3.org/2000/09/xmldsig#';

  /// Exclusive XML Canonicalization 1.0, without comments.
  static const String exclusiveC14n = 'http://www.w3.org/2001/10/xml-exc-c14n#';

  /// The enveloped-signature transform.
  static const String envelopedSignature =
      'http://www.w3.org/2000/09/xmldsig#enveloped-signature';

  /// RSA with SHA-256.
  static const String rsaSha256 =
      'http://www.w3.org/2001/04/xmldsig-more#rsa-sha256';

  /// RSA with SHA-512.
  static const String rsaSha512 =
      'http://www.w3.org/2001/04/xmldsig-more#rsa-sha512';

  /// ECDSA with SHA-256 (RFC 4051 section 3.3), on the curve P-256.
  static const String ecdsaSha256 =
      'http://www.w3.org/2001/04/xmldsig-more#ecdsa-sha256';

  /// The SHA-256 digest.
  static const String sha256 = 'http://www.w3.org/2001/04/xmlenc#sha256';

  /// The SHA-512 digest.
  static const String sha512 = 'http://www.w3.org/2001/04/xmlenc#sha512';

  /// The XML namespace the `xml:` prefix is bound to.
  static const String xmlNamespace = 'http://www.w3.org/XML/1998/namespace';

  /// The namespace `xmlns` declarations are in.
  static const String xmlnsNamespace = 'http://www.w3.org/2000/xmlns/';
}

/// Exclusive XML Canonicalization 1.0 (without comments) of an element and its
/// subtree.
///
/// The serialisation a signature is computed over: namespace declarations
/// rendered only where an element or attribute uses them, attributes in
/// canonical order, empty elements written as start and end tag, text and
/// attribute values escaped one fixed way. Two documents that differ only in
/// those respects canonicalise identically, which is what lets a signature
/// survive the identity provider's serialiser and this server's parser.
abstract final class TomExclusiveCanonicalizer {
  /// The canonical form of [apex] and its subtree, leaving out [omit] (the
  /// enveloped signature) wherever it occurs.
  ///
  /// [inclusivePrefixes] is the `InclusiveNamespaces` prefix list; `#default`
  /// names the default namespace.
  static String canonicalize(
    XmlElement apex, {
    Set<String> inclusivePrefixes = const {},
    XmlNode? omit,
  }) {
    final buffer = StringBuffer();
    final inclusive = {
      for (final prefix in inclusivePrefixes)
        prefix == '#default' ? '' : prefix,
    };
    _element(apex, _inScopeAbove(apex), const {}, inclusive, omit, buffer);
    return buffer.toString();
  }

  /// The namespaces in scope at [element]'s parent: what an apex inherits from
  /// ancestors that are not part of the output.
  static Map<String, String> _inScopeAbove(XmlElement element) {
    final chain = <XmlElement>[];
    for (var node = element.parent; node is XmlElement; node = node.parent) {
      chain.add(node);
    }
    final scope = <String, String>{};
    for (final ancestor in chain.reversed) {
      scope.addAll(_declaredBy(ancestor));
    }
    return scope;
  }

  /// The namespace declarations on [element], prefix (`''` for the default)
  /// to URI.
  static Map<String, String> _declaredBy(XmlElement element) => {
    for (final attribute in element.attributes)
      if (attribute.name.qualified == 'xmlns')
        '': attribute.value
      else if (attribute.name.prefix == 'xmlns')
        attribute.name.local: attribute.value,
  };

  static bool _isDeclaration(XmlAttribute attribute) =>
      attribute.name.qualified == 'xmlns' || attribute.name.prefix == 'xmlns';

  static void _element(
    XmlElement element,
    Map<String, String> inheritedScope,
    Map<String, String> rendered,
    Set<String> inclusive,
    XmlNode? omit,
    StringBuffer out,
  ) {
    final scope = {...inheritedScope, ..._declaredBy(element)};
    final attributes = element.attributes.where((a) => !_isDeclaration(a));

    final utilized = <String>{
      element.name.prefix ?? '',
      for (final attribute in attributes)
        if (attribute.name.prefix != null && attribute.name.prefix != 'xml')
          attribute.name.prefix!,
      for (final prefix in inclusive)
        if (scope.containsKey(prefix)) prefix,
    };

    final declarations = <String, String>{};
    for (final prefix in utilized) {
      final uri = scope[prefix];
      if (prefix.isEmpty) {
        final defaultUri = uri ?? '';
        final previous = rendered[''] ?? '';
        if (defaultUri != previous) declarations[''] = defaultUri;
        continue;
      }
      if (uri == null) {
        throw TomSamlException(
          'saml.xml.unbound_prefix',
          "The XML uses the namespace prefix '$prefix' without declaring it.",
          parameters: {'prefix': prefix},
        );
      }
      if (rendered[prefix] != uri) declarations[prefix] = uri;
    }
    final nowRendered = {...rendered, ...declarations};

    out
      ..write('<')
      ..write(element.name.qualified);
    for (final prefix in declarations.keys.toList()..sort()) {
      out
        ..write(prefix.isEmpty ? ' xmlns="' : ' xmlns:$prefix="')
        ..write(_escapeAttribute(declarations[prefix]!))
        ..write('"');
    }
    final sorted = attributes.toList()
      ..sort((a, b) {
        final byNamespace = _attributeNamespace(
          a,
          scope,
        ).compareTo(_attributeNamespace(b, scope));
        return byNamespace != 0
            ? byNamespace
            : a.name.local.compareTo(b.name.local);
      });
    for (final attribute in sorted) {
      out
        ..write(' ')
        ..write(attribute.name.qualified)
        ..write('="')
        ..write(_escapeAttribute(attribute.value))
        ..write('"');
    }
    out.write('>');

    for (final child in element.children) {
      if (identical(child, omit)) continue;
      switch (child) {
        case XmlElement():
          _element(child, scope, nowRendered, inclusive, omit, out);
        case XmlCDATA():
          out.write(_escapeText(child.value));
        case XmlText():
          out.write(_escapeText(child.value));
        case XmlProcessing():
          out
            ..write('<?')
            ..write(child.target)
            ..write(child.value.isEmpty ? '' : ' ${child.value}')
            ..write('?>');
        default:
          // Comments are not part of the canonical form "without comments".
          break;
      }
    }

    out
      ..write('</')
      ..write(element.name.qualified)
      ..write('>');
  }

  /// An attribute's namespace URI for ordering: `''` for an unprefixed
  /// attribute, which is in no namespace whatever the default namespace is.
  static String _attributeNamespace(
    XmlAttribute attribute,
    Map<String, String> scope,
  ) {
    final prefix = attribute.name.prefix;
    if (prefix == null) return '';
    if (prefix == 'xml') return TomXmlDsig.xmlNamespace;
    return scope[prefix] ?? '';
  }

  static String _escapeText(String text) => text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('\r', '&#xD;');

  static String _escapeAttribute(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('"', '&quot;')
      .replaceAll('\t', '&#x9;')
      .replaceAll('\n', '&#xA;')
      .replaceAll('\r', '&#xD;');
}

/// Verifies the enveloped XML signature on a SAML element against a fixed set
/// of trusted keys: RSA keys, and EC keys on the curve P-256.
class TomXmlSignatureVerifier {
  /// Creates a verifier trusting [keys] — the peer's configured signing keys
  /// (an identity provider's, or a registered service provider's). Several,
  /// because a peer rotating its key publishes both for a while.
  const TomXmlSignatureVerifier(this.keys);

  /// The keys a signature may verify against: `pc.RSAPublicKey` for RSA
  /// signatures, `pc.ECPublicKey` on P-256 for ECDSA signatures; a key of the
  /// other kind, or on another curve, verifies nothing.
  final List<pc.PublicKey> keys;

  /// The signature algorithms accepted.
  static const Set<String> signatureAlgorithms = {
    TomXmlDsig.rsaSha256,
    TomXmlDsig.rsaSha512,
    TomXmlDsig.ecdsaSha256,
  };

  /// The enveloped signature among [signed]'s children, or `null` when it has
  /// none.
  ///
  /// Throws `saml.signature.ambiguous` when there are several.
  static XmlElement? signatureOf(XmlElement signed) {
    final signatures = _children(signed, TomXmlDsig.namespace, 'Signature');
    if (signatures.length > 1) {
      throw TomSamlException(
        'saml.signature.ambiguous',
        'The element <${signed.name.qualified}> carries more than one '
            'signature.',
      );
    }
    return signatures.isEmpty ? null : signatures.single;
  }

  /// Verifies the enveloped signature that is a direct child of [signed] and
  /// covers it, in [document]; throws a [TomSamlException] unless it does.
  ///
  /// | Key | Meaning |
  /// | --- | ------- |
  /// | `saml.signature.missing` | [signed] carries no signature. |
  /// | `saml.signature.unsupported_algorithm` | A canonicalization, transform, signature or digest algorithm outside the accepted profile. |
  /// | `saml.signature.wrong_reference` | The signature does not reference exactly [signed], by an `ID` unique in the document. |
  /// | `saml.signature.digest_mismatch` | The signed element was changed after signing. |
  /// | `saml.signature.invalid` | The signature does not verify against any trusted key. |
  void verify(XmlElement signed, XmlDocument document) {
    final signature = signatureOf(signed);
    if (signature == null) {
      throw TomSamlException(
        'saml.signature.missing',
        'The element <${signed.name.qualified}> is not signed.',
      );
    }
    final signedInfo = _single(signature, 'SignedInfo');

    final canonicalization = _single(signedInfo, 'CanonicalizationMethod');
    _requireAlgorithm(canonicalization, const {TomXmlDsig.exclusiveC14n});
    final signedInfoPrefixes = _inclusivePrefixes(canonicalization);

    final signatureMethod = _requireAlgorithm(
      _single(signedInfo, 'SignatureMethod'),
      signatureAlgorithms,
    );

    final references = _children(signedInfo, TomXmlDsig.namespace, 'Reference');
    final id = signed.getAttribute('ID') ?? '';
    if (references.length != 1 ||
        id.isEmpty ||
        references.single.getAttribute('URI') != '#$id' ||
        _elementsWithId(document, id) != 1) {
      throw TomSamlException(
        'saml.signature.wrong_reference',
        'The signature on <${signed.name.qualified}> does not reference that '
            'element alone by an ID unique in the document.',
      );
    }
    final reference = references.single;

    final transforms = _optional(reference, 'Transforms');
    final transformAlgorithms = <String>[];
    var referencePrefixes = <String>{};
    for (final transform
        in transforms == null
            ? const <XmlElement>[]
            : _children(transforms, TomXmlDsig.namespace, 'Transform')) {
      final algorithm = _requireAlgorithm(transform, const {
        TomXmlDsig.envelopedSignature,
        TomXmlDsig.exclusiveC14n,
      });
      transformAlgorithms.add(algorithm);
      if (algorithm == TomXmlDsig.exclusiveC14n) {
        referencePrefixes = _inclusivePrefixes(transform);
      }
    }
    if (!transformAlgorithms.contains(TomXmlDsig.envelopedSignature)) {
      throw TomSamlException(
        'saml.signature.unsupported_algorithm',
        'The signature does not apply the enveloped-signature transform, so it '
            'cannot cover the element that contains it.',
      );
    }

    final digestAlgorithm = _requireAlgorithm(
      _single(reference, 'DigestMethod'),
      const {TomXmlDsig.sha256, TomXmlDsig.sha512},
    );
    final expectedDigest = _base64Of(_single(reference, 'DigestValue'));
    final canonicalSigned = TomExclusiveCanonicalizer.canonicalize(
      signed,
      inclusivePrefixes: referencePrefixes,
      omit: signature,
    );
    final actualDigest = _digest(digestAlgorithm, utf8.encode(canonicalSigned));
    if (!_constantTimeEquals(actualDigest, expectedDigest)) {
      throw TomSamlException(
        'saml.signature.digest_mismatch',
        'The content of <${signed.name.qualified}> does not match the digest '
            'its signature covers; it was changed after signing.',
      );
    }

    final canonicalSignedInfo = TomExclusiveCanonicalizer.canonicalize(
      signedInfo,
      inclusivePrefixes: signedInfoPrefixes,
    );
    final signatureBytes = _base64Of(_single(signature, 'SignatureValue'));
    final data = Uint8List.fromList(utf8.encode(canonicalSignedInfo));
    for (final key in keys) {
      if (verifySignatureValue(signatureMethod, key, data, signatureBytes)) {
        return;
      }
    }
    throw TomSamlException(
      'saml.signature.invalid',
      'The signature on <${signed.name.qualified}> does not verify against any '
          'of the configured certificates of its sender.',
    );
  }

  /// Verifies the enveloped signature on [document]'s root element — how a
  /// protocol message of the HTTP-POST binding (an `AuthnRequest`, a
  /// `LogoutRequest` or `LogoutResponse`) is signed: its one reference must
  /// name the root's `ID`, unique in the document. Throws as [verify].
  void verifyMessage(XmlDocument document) =>
      verify(document.rootElement, document);

  /// Whether [signature] is a valid [algorithm] signature of [data] by [key].
  ///
  /// An RSA algorithm verifies only with a `pc.RSAPublicKey`, ECDSA-SHA256
  /// only with a `pc.ECPublicKey` on P-256 and a 64-byte `r‖s` value; any
  /// other combination, and an algorithm outside [signatureAlgorithms], is
  /// `false`.
  static bool verifySignatureValue(
    String algorithm,
    pc.PublicKey key,
    List<int> data,
    List<int> signature,
  ) {
    final bytes = Uint8List.fromList(data);
    final value = Uint8List.fromList(signature);
    return switch ((algorithm, key)) {
      (
        TomXmlDsig.rsaSha256 || TomXmlDsig.rsaSha512,
        final pc.RSAPublicKey rsa,
      ) =>
        _verifyRsa(algorithm, rsa, bytes, value),
      (TomXmlDsig.ecdsaSha256, final pc.ECPublicKey ec) => _verifyEcdsa(
        ec,
        bytes,
        value,
      ),
      _ => false,
    };
  }

  /// The signature algorithm [key] signs under: RSA-SHA256 for an RSA key,
  /// ECDSA-SHA256 for an EC key on P-256.
  static String signatureAlgorithmOf(pc.PrivateKey key) => switch (key) {
    pc.RSAPrivateKey() => TomXmlDsig.rsaSha256,
    pc.ECPrivateKey() when _isP256(key.parameters) => TomXmlDsig.ecdsaSha256,
    // throws-outside-family: programmer error — a key of a kind the profile
    // does not sign with.
    _ => throw ArgumentError.value(
      key,
      'key',
      'is neither an RSA key nor an EC key on P-256',
    ),
  };

  /// The [algorithm] signature of [data] with [key] — RSA PKCS#1 v1.5, or
  /// ECDSA as the raw `r‖s` XML Signature uses (RFC 4051 section 3.3), its
  /// nonce derived deterministically (RFC 6979).
  static Uint8List signWith(
    String algorithm,
    pc.PrivateKey key,
    List<int> data,
  ) => switch ((algorithm, key)) {
    (
      TomXmlDsig.rsaSha256 || TomXmlDsig.rsaSha512,
      final pc.RSAPrivateKey rsa,
    ) =>
      signRsa(algorithm, rsa, data),
    (TomXmlDsig.ecdsaSha256, final pc.ECPrivateKey ec)
        when _isP256(ec.parameters) =>
      signEcdsa(ec, data),
    _ => throw TomSamlException(
      'saml.signature.unsupported_algorithm',
      'The signature algorithm $algorithm cannot sign with this key.',
      parameters: {'algorithm': algorithm},
    ),
  };

  /// The ECDSA-SHA256 signature of [data] with [key] (P-256) as XML
  /// Signature writes it: `r` and `s`, 32 bytes each, big-endian, one after
  /// the other (RFC 4051 section 3.3) — not the DER of a JWS or X.509. The
  /// nonce is derived from the key and the message (RFC 6979), so the same
  /// input always gives the same signature.
  static Uint8List signEcdsa(pc.ECPrivateKey key, List<int> data) {
    final signer = pc.ECDSASigner(
      pc.SHA256Digest(),
      pc.HMac(pc.SHA256Digest(), 64),
    )..init(true, pc.PrivateKeyParameter<pc.ECPrivateKey>(key));
    final signature =
        signer.generateSignature(Uint8List.fromList(data)) as pc.ECSignature;
    return Uint8List.fromList([
      ..._unsigned32(signature.r),
      ..._unsigned32(signature.s),
    ]);
  }

  static bool _verifyEcdsa(
    pc.ECPublicKey key,
    Uint8List data,
    Uint8List signature,
  ) {
    if (!_isP256(key.parameters) || signature.length != 64) return false;
    final r = _bigInt(signature.sublist(0, 32));
    final s = _bigInt(signature.sublist(32));
    final n = key.parameters!.n;
    if (r == BigInt.zero || s == BigInt.zero || r >= n || s >= n) return false;
    final signer = pc.ECDSASigner(pc.SHA256Digest())
      ..init(false, pc.PublicKeyParameter<pc.ECPublicKey>(key));
    try {
      return signer.verifySignature(data, pc.ECSignature(r, s));
    } on Object {
      // A point that is not on the curve is not this key's signature.
      return false;
    }
  }

  static bool _isP256(pc.ECDomainParameters? parameters) =>
      parameters != null &&
      parameters.n == pc.ECCurve_secp256r1().n &&
      parameters.G == pc.ECCurve_secp256r1().G;

  static List<int> _unsigned32(BigInt value) {
    final bytes = List<int>.filled(32, 0);
    var rest = value;
    for (var i = 31; i >= 0; i--) {
      bytes[i] = (rest & BigInt.from(0xff)).toInt();
      rest >>= 8;
    }
    return bytes;
  }

  static BigInt _bigInt(List<int> bytes) {
    var value = BigInt.zero;
    for (final byte in bytes) {
      value = (value << 8) | BigInt.from(byte);
    }
    return value;
  }

  /// Signs [target] in place with an enveloped signature that [verify]
  /// accepts: exclusive canonicalization, the enveloped-signature transform,
  /// SHA-256 digest and RSA-SHA256 for an RSA [key] or ECDSA-SHA256 for an EC
  /// key on P-256 ([signatureAlgorithmOf]), referencing [target]'s `ID`,
  /// placed after its `Issuer` as the SAML schema requires (first when it has
  /// none). [certificate] (base64 DER), when given, goes into the
  /// signature's `KeyInfo` so a verifier sees which published certificate
  /// signed.
  static void signEnveloped(
    XmlElement target,
    pc.PrivateKey key, {
    String? certificate,
  }) {
    final algorithm = signatureAlgorithmOf(key);
    final id = target.getAttribute('ID');
    if (id == null || id.isEmpty) {
      throw TomSamlException(
        'saml.signature.wrong_reference',
        'The element <${target.name.qualified}> has no ID to sign under.',
      );
    }
    final digest = crypto.sha256
        .convert(utf8.encode(TomExclusiveCanonicalizer.canonicalize(target)))
        .bytes;
    final keyInfo = certificate == null
        ? ''
        : '<ds:KeyInfo><ds:X509Data><ds:X509Certificate>$certificate'
              '</ds:X509Certificate></ds:X509Data></ds:KeyInfo>';
    final signature = XmlDocumentFragment.parse(
      '<ds:Signature xmlns:ds="${TomXmlDsig.namespace}">'
      '<ds:SignedInfo>'
      '<ds:CanonicalizationMethod Algorithm="${TomXmlDsig.exclusiveC14n}"/>'
      '<ds:SignatureMethod Algorithm="$algorithm"/>'
      '<ds:Reference URI="#$id">'
      '<ds:Transforms>'
      '<ds:Transform Algorithm="${TomXmlDsig.envelopedSignature}"/>'
      '<ds:Transform Algorithm="${TomXmlDsig.exclusiveC14n}"/>'
      '</ds:Transforms>'
      '<ds:DigestMethod Algorithm="${TomXmlDsig.sha256}"/>'
      '<ds:DigestValue>${base64.encode(digest)}</ds:DigestValue>'
      '</ds:Reference>'
      '</ds:SignedInfo>'
      '<ds:SignatureValue></ds:SignatureValue>'
      '$keyInfo'
      '</ds:Signature>',
    ).firstElementChild!.copy();
    final issuerIndex = target.children.indexWhere(
      (n) => n is XmlElement && n.name.local == 'Issuer',
    );
    target.children.insert(issuerIndex + 1, signature);
    final signedInfo = signature.childElements.first;
    final value = signWith(
      algorithm,
      key,
      utf8.encode(TomExclusiveCanonicalizer.canonicalize(signedInfo)),
    );
    signature.childElements
        .firstWhere((e) => e.name.local == 'SignatureValue')
        .innerText = base64.encode(
      value,
    );
  }

  /// The RSA signature of [data] with [key] under [algorithm] — the signing
  /// half of [verify], for an SP that signs what it sends.
  static Uint8List signRsa(
    String algorithm,
    pc.RSAPrivateKey key,
    List<int> data,
  ) {
    final signer = _signer(algorithm)
      ..init(true, pc.PrivateKeyParameter<pc.RSAPrivateKey>(key));
    return signer.generateSignature(Uint8List.fromList(data)).bytes;
  }

  static bool _verifyRsa(
    String algorithm,
    pc.RSAPublicKey key,
    Uint8List data,
    Uint8List signature,
  ) {
    final signer = _signer(algorithm)
      ..init(false, pc.PublicKeyParameter<pc.RSAPublicKey>(key));
    try {
      return signer.verifySignature(data, pc.RSASignature(signature));
    } on ArgumentError {
      // A signature of the wrong length for this key is not this key's.
      return false;
    }
  }

  static pc.RSASigner _signer(String algorithm) => switch (algorithm) {
    TomXmlDsig.rsaSha256 => pc.RSASigner(
      pc.SHA256Digest(),
      '0609608648016503040201',
    ),
    TomXmlDsig.rsaSha512 => pc.RSASigner(
      pc.SHA512Digest(),
      '0609608648016503040203',
    ),
    _ => throw TomSamlException(
      'saml.signature.unsupported_algorithm',
      'The signature algorithm $algorithm is not supported.',
      parameters: {'algorithm': algorithm},
    ),
  };

  static List<int> _digest(String algorithm, List<int> data) =>
      algorithm == TomXmlDsig.sha512
      ? crypto.sha512.convert(data).bytes
      : crypto.sha256.convert(data).bytes;

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }

  static int _elementsWithId(XmlDocument document, String id) => document
      .descendantElements
      .where((element) => element.getAttribute('ID') == id)
      .length;

  static Set<String> _inclusivePrefixes(XmlElement method) {
    for (final child in method.childElements) {
      if (child.name.local == 'InclusiveNamespaces' &&
          child.name.namespaceUri == TomXmlDsig.exclusiveC14n) {
        return (child.getAttribute('PrefixList') ?? '')
            .split(RegExp(r'\s+'))
            .where((prefix) => prefix.isNotEmpty)
            .toSet();
      }
    }
    return const {};
  }

  static String _requireAlgorithm(XmlElement method, Set<String> accepted) {
    final algorithm = method.getAttribute('Algorithm') ?? '';
    if (!accepted.contains(algorithm)) {
      throw TomSamlException(
        'saml.signature.unsupported_algorithm',
        'The signature uses the algorithm "$algorithm" for '
            '<${method.name.local}>; accepted: ${accepted.join(', ')}.',
        parameters: {'algorithm': algorithm},
      );
    }
    return algorithm;
  }

  static Uint8List _base64Of(XmlElement element) {
    try {
      return base64.decode(element.innerText.replaceAll(RegExp(r'\s+'), ''));
    } on FormatException catch (error) {
      throw TomSamlException(
        'saml.signature.malformed',
        'The signature element <${element.name.local}> is not valid base64.',
        rootException: error,
      );
    }
  }

  static List<XmlElement> _children(
    XmlElement parent,
    String namespace,
    String local,
  ) => [
    for (final child in parent.childElements)
      if (child.name.local == local && child.name.namespaceUri == namespace)
        child,
  ];

  static XmlElement? _optional(XmlElement parent, String local) {
    final found = _children(parent, TomXmlDsig.namespace, local);
    return found.isEmpty ? null : found.first;
  }

  static XmlElement _single(XmlElement parent, String local) {
    final found = _children(parent, TomXmlDsig.namespace, local);
    if (found.length != 1) {
      throw TomSamlException(
        'saml.signature.malformed',
        'The signature has ${found.length} <$local> elements where it must '
            'have one.',
        parameters: {'element': local},
      );
    }
    return found.single;
  }
}

/// What kind of SAML message [TomSamlXml.parse] reads: its form field and the
/// keys its refusals carry.
enum TomSamlMessageKind {
  /// A `Response` or `LogoutResponse` (`SAMLResponse`).
  response(
    'SAMLResponse',
    malformedKey: 'saml.response.malformed',
    doctypeKey: 'saml.response.doctype',
  ),

  /// An `AuthnRequest` or `LogoutRequest` (`SAMLRequest`).
  request(
    'SAMLRequest',
    malformedKey: 'saml.request.malformed',
    doctypeKey: 'saml.request.doctype',
  );

  const TomSamlMessageKind(
    this.parameter, {
    required this.malformedKey,
    required this.doctypeKey,
  });

  /// The form or query parameter the message travels in.
  final String parameter;

  /// The key of a message that cannot be read: not base64, not DEFLATE, too
  /// large, not UTF-8, not XML, or another root element.
  final String malformedKey;

  /// The key of a message that declares a document type or an entity.
  final String doctypeKey;
}

/// The one hardened parse of a SAML message, for every message this server
/// reads — as service provider and as identity provider.
///
/// | Step | Refused as |
/// | --- | --- |
/// | base64 (whitespace ignored) | `<kind>.malformed` |
/// | more than [maxMessageBytes] decoded | `<kind>.malformed` |
/// | the HTTP-Redirect binding's DEFLATE, inflated beyond [maxMessageBytes] or not DEFLATE | `<kind>.malformed` |
/// | not UTF-8, or an XML declaration naming another encoding | `<kind>.malformed` |
/// | a `<!DOCTYPE` or `<!ENTITY` declaration | `<kind>.doctype` |
/// | not XML | `<kind>.malformed` |
/// | a root element other than those asked for, in the SAML protocol namespace | `<kind>.malformed` |
///
/// `<kind>` is `saml.response` or `saml.request` ([TomSamlMessageKind]).
///
/// A document type is never part of SAML; refusing it before the parse is
/// what keeps external entities (XXE) and entity expansion out, whatever the
/// XML parser would do with them. Line ends are normalised as an XML parser
/// must (XML 1.0, section 2.11) before anything is canonicalised, so the
/// canonical form matches the signer's.
abstract final class TomSamlXml {
  /// The SAML 2.0 protocol namespace.
  static const String protocolNamespace =
      'urn:oasis:names:tc:SAML:2.0:protocol';

  /// The largest message accepted — decoded, and again inflated. A real SAML
  /// message is a few kilobytes; a megabyte bounds what a hostile post or a
  /// DEFLATE bomb can make the server parse.
  static const int maxMessageBytes = 1024 * 1024;

  /// The document [encoded] holds — the base64 form field or query value —
  /// read as [kind]; [deflated] for the HTTP-Redirect binding, whose message
  /// is DEFLATE-compressed before the base64. [roots] are the local names of
  /// the protocol-namespace root elements accepted (`Response`,
  /// `AuthnRequest`, ...); none accepts any root.
  static XmlDocument parse(
    String encoded, {
    required TomSamlMessageKind kind,
    bool deflated = false,
    Set<String> roots = const {},
  }) {
    List<int> bytes;
    try {
      bytes = base64.decode(encoded.replaceAll(RegExp(r'\s+'), ''));
    } on FormatException catch (error) {
      throw _malformed(kind, 'The ${kind.parameter} is not base64.', error);
    }
    if (bytes.length > maxMessageBytes) {
      throw _malformed(
        kind,
        'The ${kind.parameter} is larger than $maxMessageBytes bytes.',
      );
    }
    if (deflated) bytes = _inflate(bytes, kind);
    final String xml;
    try {
      xml = utf8
          .decode(bytes, allowMalformed: false)
          .replaceAll('\r\n', '\n')
          .replaceAll('\r', '\n');
    } on FormatException catch (error) {
      throw _malformed(kind, 'The ${kind.parameter} is not UTF-8.', error);
    }
    return parseXml(xml, kind: kind, roots: roots);
  }

  /// [xml], already decoded, read as [parse] reads it from the encoding
  /// check on.
  static XmlDocument parseXml(
    String xml, {
    required TomSamlMessageKind kind,
    Set<String> roots = const {},
  }) {
    final declaration = RegExp(
      r'''^\s*<\?xml[^>]*\bencoding\s*=\s*["']([^"']*)["']''',
    ).firstMatch(xml);
    final encoding = declaration?.group(1)?.toLowerCase();
    if (encoding != null && encoding != 'utf-8' && encoding != 'utf8') {
      throw _malformed(
        kind,
        'The ${kind.parameter} declares the encoding $encoding; SAML '
        'messages are UTF-8.',
      );
    }
    final upper = xml.toUpperCase();
    if (upper.contains('<!DOCTYPE') || upper.contains('<!ENTITY')) {
      throw TomSamlException(
        kind.doctypeKey,
        'The ${kind.parameter} declares a document type or an entity, which '
        'SAML never does.',
      );
    }
    final XmlDocument document;
    try {
      document = XmlDocument.parse(xml);
    } catch (error) {
      throw _malformed(kind, 'The ${kind.parameter} is not XML.', error);
    }
    final root = document.rootElement;
    if (roots.isNotEmpty &&
        (root.name.namespaceUri != protocolNamespace ||
            !roots.contains(root.name.local))) {
      throw _malformed(
        kind,
        'The message is not a SAML ${roots.join(' or ')}.',
      );
    }
    return document;
  }

  /// [data] inflated (raw DEFLATE, RFC 1951), refused as soon as it grows
  /// beyond [maxMessageBytes] — the whole output is never held first.
  static List<int> _inflate(List<int> data, TomSamlMessageKind kind) {
    final filter = RawZLibFilter.inflateFilter(raw: true);
    final out = BytesBuilder(copy: false);
    void drain({required bool end}) {
      for (
        var chunk = filter.processed(end: end);
        chunk != null;
        chunk = filter.processed(end: end)
      ) {
        out.add(chunk);
        if (out.length > maxMessageBytes) {
          throw _malformed(
            kind,
            'The ${kind.parameter} inflates to more than $maxMessageBytes '
            'bytes.',
          );
        }
      }
    }

    try {
      filter.process(data, 0, data.length);
      drain(end: false);
      drain(end: true);
    } on TomSamlException {
      rethrow;
    } on Object catch (error) {
      throw _malformed(kind, 'The ${kind.parameter} is not DEFLATE.', error);
    }
    return out.takeBytes();
  }

  static TomSamlException _malformed(
    TomSamlMessageKind kind,
    String message, [
    Object? cause,
  ]) => TomSamlException(kind.malformedKey, message, rootException: cause);
}

/// The HTTP-Redirect binding (SAML Bindings 2.0, section 3.4): a message
/// DEFLATE-compressed and base64-encoded into the query string, its
/// signature — when it has one — over the query string itself, not the XML.
///
/// The signed octets are `SAMLRequest=…` (or `SAMLResponse=…`), then
/// `&RelayState=…` when present, then `&SigAlg=…`, each value exactly as
/// URL-encoded by the sender (section 3.4.4.1). A receiver must therefore
/// rebuild them from the query string as it arrived, never from decoded and
/// re-encoded values: two encoders that differ in case or in which characters
/// they escape would otherwise disagree. Where the parameters stand in the
/// received query does not matter; the octets are always rebuilt in that
/// order, so a signature its sender computed over another order does not
/// verify.
abstract final class TomSamlRedirectBinding {
  /// The signature algorithms accepted in `SigAlg`.
  static const Set<String> signatureAlgorithms = {
    TomXmlDsig.rsaSha256,
    TomXmlDsig.ecdsaSha256,
  };

  /// The query string carrying [xml] as [kind] with [relayState], signed with
  /// [signingKey] when given (RSA-SHA256 or ECDSA-SHA256 by the key,
  /// [TomXmlSignatureVerifier.signatureAlgorithmOf]).
  ///
  /// The query is assembled by hand, because the signature is over it
  /// exactly as sent: a URI builder may encode differently.
  static String encode(
    String xml, {
    required TomSamlMessageKind kind,
    String? relayState,
    pc.PrivateKey? signingKey,
  }) {
    final deflated = ZLibCodec(raw: true).encode(utf8.encode(xml));
    var query =
        '${kind.parameter}='
        '${Uri.encodeQueryComponent(base64.encode(deflated))}';
    if (relayState != null) {
      query += '&RelayState=${Uri.encodeQueryComponent(relayState)}';
    }
    if (signingKey == null) return query;
    final algorithm = TomXmlSignatureVerifier.signatureAlgorithmOf(signingKey);
    query += '&SigAlg=${Uri.encodeQueryComponent(algorithm)}';
    final signature = TomXmlSignatureVerifier.signWith(
      algorithm,
      signingKey,
      utf8.encode(query),
    );
    return '$query&Signature='
        '${Uri.encodeQueryComponent(base64.encode(signature))}';
  }

  /// The parameters of [rawQuery] (the query string without `?`) with their
  /// values as sent, still URL-encoded.
  ///
  /// Throws `saml.redirect.malformed` when a parameter appears twice: which
  /// of the two a signature covers would be the reader's guess.
  static Map<String, String> rawParameters(String rawQuery) {
    final parameters = <String, String>{};
    for (final pair in rawQuery.split('&')) {
      if (pair.isEmpty) continue;
      final equals = pair.indexOf('=');
      final name = equals < 0 ? pair : pair.substring(0, equals);
      if (parameters.containsKey(name)) {
        throw TomSamlException(
          'saml.redirect.malformed',
          'The query carries the parameter $name twice.',
          parameters: {'parameter': name},
        );
      }
      parameters[name] = equals < 0 ? '' : pair.substring(equals + 1);
    }
    return parameters;
  }

  /// Whether [rawQuery] carries a signature (`Signature` or `SigAlg`).
  static bool isSigned(String rawQuery) {
    final parameters = rawParameters(rawQuery);
    return parameters.containsKey('Signature') ||
        parameters.containsKey('SigAlg');
  }

  /// The document the message of [rawQuery] holds, read through
  /// [TomSamlXml.parse] as [kind] with [roots].
  ///
  /// Throws `saml.redirect.malformed` when the query carries no message of
  /// [kind] or a value that is not URL-encoded.
  static XmlDocument read(
    String rawQuery, {
    required TomSamlMessageKind kind,
    Set<String> roots = const {},
  }) {
    final raw = rawParameters(rawQuery)[kind.parameter];
    if (raw == null) {
      throw TomSamlException(
        'saml.redirect.malformed',
        'The query carries no ${kind.parameter}.',
        parameters: {'parameter': kind.parameter},
      );
    }
    return TomSamlXml.parse(
      _decode(raw),
      kind: kind,
      deflated: true,
      roots: roots,
    );
  }

  /// The query parameter [name] of [rawQuery], URL-decoded, or `null`.
  static String? parameter(String rawQuery, String name) {
    final raw = rawParameters(rawQuery)[name];
    return raw == null ? null : _decode(raw);
  }

  /// Verifies the signature of [rawQuery] — the query string as received,
  /// without `?` — against [keys] (the sender's registered certificates);
  /// throws a [TomSamlException] unless it verifies.
  ///
  /// | Key | Meaning |
  /// | --- | ------- |
  /// | `saml.redirect.malformed` | A parameter twice, no message or two (`SAMLRequest` and `SAMLResponse`), or a value that is not URL-encoded. |
  /// | `saml.signature.missing` | No `Signature` or no `SigAlg`. |
  /// | `saml.signature.unsupported_algorithm` | `SigAlg` is neither RSA-SHA256 nor ECDSA-SHA256. |
  /// | `saml.signature.malformed` | The `Signature` is not base64. |
  /// | `saml.signature.invalid` | The signature does not verify against any of [keys] over the octets rebuilt as received. |
  static void verifySignature(String rawQuery, List<pc.PublicKey> keys) {
    final parameters = rawParameters(rawQuery);
    final messages = [
      for (final kind in TomSamlMessageKind.values)
        if (parameters.containsKey(kind.parameter)) kind.parameter,
    ];
    if (messages.length != 1) {
      throw TomSamlException(
        'saml.redirect.malformed',
        messages.isEmpty
            ? 'The query carries no SAML message.'
            : 'The query carries both a SAMLRequest and a SAMLResponse.',
      );
    }
    final rawSignature = parameters['Signature'];
    final rawAlgorithm = parameters['SigAlg'];
    if (rawSignature == null || rawAlgorithm == null) {
      throw TomSamlException(
        'saml.signature.missing',
        'The query is not signed: it carries no '
            '${rawSignature == null ? 'Signature' : 'SigAlg'}.',
      );
    }
    final algorithm = _decode(rawAlgorithm);
    if (!signatureAlgorithms.contains(algorithm)) {
      throw TomSamlException(
        'saml.signature.unsupported_algorithm',
        'The query is signed with "$algorithm"; accepted: '
            '${signatureAlgorithms.join(', ')}.',
        parameters: {'algorithm': algorithm},
      );
    }
    final List<int> signature;
    try {
      signature = base64.decode(
        _decode(rawSignature).replaceAll(RegExp(r'\s+'), ''),
      );
    } on FormatException catch (error) {
      throw TomSamlException(
        'saml.signature.malformed',
        'The query signature is not base64.',
        rootException: error,
      );
    }
    final message = messages.single;
    final relayState = parameters['RelayState'];
    final octets = utf8.encode(
      '$message=${parameters[message]}'
      '${relayState == null ? '' : '&RelayState=$relayState'}'
      '&SigAlg=$rawAlgorithm',
    );
    for (final key in keys) {
      if (TomXmlSignatureVerifier.verifySignatureValue(
        algorithm,
        key,
        octets,
        signature,
      )) {
        return;
      }
    }
    throw TomSamlException(
      'saml.signature.invalid',
      'The query signature does not verify against any of the configured '
          'certificates of its sender.',
    );
  }

  static String _decode(String raw) {
    try {
      return Uri.decodeQueryComponent(raw);
    } on ArgumentError catch (error) {
      throw TomSamlException(
        'saml.redirect.malformed',
        'A query value is not URL-encoded.',
        rootException: error,
      );
    }
  }
}
