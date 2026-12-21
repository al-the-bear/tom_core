/// A tenant's SAML keys, kept in its tenant key store: the identity-provider
/// signing key and the service-provider key, each published with a
/// certificate and rolled over with an overlap.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:pointycastle/export.dart' as pc;
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:xml/xml.dart';

import 'jwt_keys.dart';
import 'saml_provider.dart';
import 'saml_xml_signature.dart';
import 'self_signed_certificate.dart';
import 'tenant_keys.dart';

/// One SAML key of a tenant: its private half, its public half and the
/// certificate it is published as.
class TomSamlKeyPair {
  /// The pair of [info], with [privateKey], [publicKey] and [certificate].
  const TomSamlKeyPair({
    required this.info,
    required this.privateKey,
    required this.publicKey,
    required this.certificate,
  });

  /// The key as the tenant key store describes it (id, state, validity).
  final TomTenantKeyInfo info;

  /// What it signs and decrypts with.
  final pc.RSAPrivateKey privateKey;

  /// What a peer verifies and encrypts with.
  final pc.RSAPublicKey publicKey;

  /// Its self-signed certificate, base64 DER, as metadata publishes it.
  final String certificate;
}

/// A tenant's SAML keys in its tenant key store ([TomTenantKeys]):
///
/// - the **identity-provider signing key** (purpose `saml-signing`), which
///   signs the assertions and responses the tenant issues to a service
///   provider ([signAsIdentityProvider]) and is published in the tenant's
///   identity-provider metadata ([identityProviderMetadata]);
/// - the **service-provider key** (purpose `saml-sp`), which signs the
///   authentication requests the tenant sends to an identity provider and
///   decrypts the assertions encrypted to it (`TomSamlFlow`), published in
///   the service-provider metadata.
///
/// Both are RSA (RS256) keys. Each is published as a self-signed certificate
/// derived from the key itself ([TomSelfSignedCertificate]), so no
/// certificate is stored and every node publishes the same one.
///
/// **The roll-over.** `generateTenantKey(purpose: …)` makes the next key,
/// which the metadata lists beside the active one from then on — the overlap,
/// in which a peer learns the new certificate. `rotateTenantKey` makes it
/// active: it signs from then on, while the old key, now retired, stays
/// listed and still verifies and decrypts until its window ends or
/// [TomTenantKeys.withdrawRetiredKeys] withdraws it. An assertion signed with
/// either key verifies against the metadata during the overlap, and one
/// encrypted to either certificate decrypts.
///
/// Works on the tenant in context, like [TomTenantKeys].
class TomSamlTenantKeys {
  /// The SAML keys in [keys]; certificates are valid for
  /// [certificateValidity] from their key's creation.
  TomSamlTenantKeys(
    this.keys, {
    this.certificateValidity = const Duration(days: 3650),
  });

  static TomSamlTenantKeys? _installed;

  /// The installed keys, or `null`: SAML uses the configured keys only.
  static TomSamlTenantKeys? get current => _installed;

  /// Installs [keys] as [current].
  static void install(TomSamlTenantKeys keys) => _installed = keys;

  /// Forgets the installed keys. Test support.
  static void reset() => _installed = null;

  /// The tenant key store.
  final TomTenantKeys keys;

  /// How long a published certificate is valid, from its key's creation.
  final Duration certificateValidity;

  /// Generates the tenant's next (or, with [activate], active) key of
  /// [purpose] — always RS256, which is what XML Signature and XML
  /// Encryption here take.
  Future<TomTenantKeyInfo> generateKey(
    TomTenantKeyPurpose purpose, {
    bool activate = false,
  }) => keys.generateTenantKey(
    algorithm: TomJwtAlgorithm.rs256,
    purpose: _require(purpose),
    activate: activate,
  );

  /// Every identity-provider signing key that is published: next, active,
  /// and retired within its window.
  Future<List<TomSamlKeyPair>> identityProviderKeys() =>
      _pairs(TomTenantKeyPurpose.samlSigning);

  /// Every service-provider key that is published and decrypts: next,
  /// active, and retired within its window.
  Future<List<TomSamlKeyPair>> serviceProviderKeys() =>
      _pairs(TomTenantKeyPurpose.samlServiceProvider);

  /// The active identity-provider signing key, or `null` for none.
  Future<TomSamlKeyPair?> identityProviderKey() =>
      _active(TomTenantKeyPurpose.samlSigning);

  /// The active service-provider key, or `null` for none.
  Future<TomSamlKeyPair?> serviceProviderKey() =>
      _active(TomTenantKeyPurpose.samlServiceProvider);

  /// Signs [target] (a `Response` or `Assertion` the tenant issues) in place
  /// with the active identity-provider key, its certificate in the
  /// signature's `KeyInfo`. Throws `tenant_keys.no_active_key` when the
  /// tenant has none.
  Future<void> signAsIdentityProvider(XmlElement target) async {
    final key = await identityProviderKey();
    if (key == null) {
      throw TomTenantKeyException.noActiveKey(TomTenantKeyPurpose.samlSigning);
    }
    TomXmlSignatureVerifier.signEnveloped(
      target,
      key.privateKey,
      certificate: key.certificate,
    );
  }

  /// The tenant's identity-provider metadata: [entityId], the single sign-on
  /// service at [ssoUrl] (HTTP-Redirect), and a signing `KeyDescriptor` for
  /// every published identity-provider key — both certificates during a
  /// roll-over.
  Future<String> identityProviderMetadata({
    required String entityId,
    required String ssoUrl,
  }) async {
    final buffer = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8"?>\n')
      ..write('<md:EntityDescriptor xmlns:md="${TomSamlNames.metadata}" ')
      ..write('entityID="${_attr(entityId)}">')
      ..write('<md:IDPSSODescriptor WantAuthnRequestsSigned="false" ')
      ..write('protocolSupportEnumeration="${TomSamlNames.protocol}">');
    for (final key in await identityProviderKeys()) {
      buffer.write(keyDescriptor('signing', key.certificate));
    }
    buffer
      ..write('<md:SingleSignOnService ')
      ..write('Binding="${TomSamlNames.redirectBinding}" ')
      ..write('Location="${_attr(ssoUrl)}"/>')
      ..write('</md:IDPSSODescriptor></md:EntityDescriptor>');
    return buffer.toString();
  }

  /// A `KeyDescriptor` of [use] (`signing` or `encryption`) publishing
  /// [certificate].
  static String keyDescriptor(String use, String certificate) =>
      '<md:KeyDescriptor use="$use">'
      '<ds:KeyInfo xmlns:ds="${TomXmlDsig.namespace}">'
      '<ds:X509Data><ds:X509Certificate>$certificate'
      '</ds:X509Certificate></ds:X509Data></ds:KeyInfo>'
      '</md:KeyDescriptor>';

  Future<TomSamlKeyPair?> _active(TomTenantKeyPurpose purpose) async {
    for (final pair in await _pairs(purpose)) {
      if (pair.info.state == TomTenantKeyState.active) return pair;
    }
    return null;
  }

  Future<List<TomSamlKeyPair>> _pairs(TomTenantKeyPurpose purpose) async => [
    for (final (info, key) in await keys.keyPairs(purpose: _require(purpose)))
      if (key.signingKey is jwt.RSAPrivateKey) _pairOf(info, key),
  ];

  TomSamlKeyPair _pairOf(TomTenantKeyInfo info, TomJwtSigningKey key) {
    final private = (key.signingKey as jwt.RSAPrivateKey).key;
    final public = pc.RSAPublicKey(private.modulus!, private.publicExponent!);
    final created = info.createdAt ?? DateTime.utc(2026);
    final serial = BigInt.parse(
      crypto.sha256
          .convert(utf8.encode(info.keyId))
          .toString()
          .substring(0, 16),
      radix: 16,
    );
    return TomSamlKeyPair(
      info: info,
      privateKey: private,
      publicKey: public,
      certificate: TomSelfSignedCertificate.build(
        privateKey: private,
        publicKey: public,
        commonName:
            '${TomTenantContext.currentId ?? 'tom'} '
            '${info.purpose.wireName}',
        notBefore: created,
        notAfter: created.add(certificateValidity),
        serial: serial >> 1,
      ),
    );
  }

  static TomTenantKeyPurpose _require(TomTenantKeyPurpose purpose) {
    if (purpose == TomTenantKeyPurpose.samlSigning ||
        purpose == TomTenantKeyPurpose.samlServiceProvider) {
      return purpose;
    }
    // throws-outside-family: programmer error — a SAML key asked for under a
    // purpose that is not SAML's.
    throw ArgumentError.value(purpose, 'purpose', 'is not a SAML purpose');
  }

  static String _attr(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('"', '&quot;');
}
