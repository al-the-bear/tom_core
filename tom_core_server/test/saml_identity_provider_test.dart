/// The SAML identity provider's protocol feature: its metadata route and the
/// signed metadata per tenant issuer, and the reference implementation of
/// every hook. The roll-over over a real tenant key store is
/// `saml_tenant_keys_db_test.dart` (SK-3, SK-3b).
library;

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:pointycastle/export.dart' as pc;
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:xml/xml.dart';

import 'fixtures/saml_metadata_schema.dart';
import 'fixtures/saml_test_idp.dart';

const _md = 'urn:oasis:names:tc:SAML:2.0:metadata';

const _acme = TomOidcIssuer(
  tenant: 'acme',
  segment: 'acme-corp',
  issuer: 'https://id.example.test/t/acme-corp',
);
const _globex = TomOidcIssuer(
  tenant: 'globex',
  segment: 'globex-inc',
  issuer: 'https://id.example.test/t/globex-inc',
);

/// Resolves the two test issuers; the key-set side is the authorization
/// server's and not used here.
class _Issuers implements TomOidcIssuerResolver {
  const _Issuers();

  @override
  Future<TomOidcIssuer?> resolve(String segment) async => switch (segment) {
    'acme-corp' => _acme,
    'globex-inc' => _globex,
    _ => null,
  };

  @override
  Future<Map<String, Object?>> keySet(TomOidcIssuer issuer) =>
      throw UnimplementedError();

  @override
  Future<TomJwtConfiguration> signingFor(TomOidcIssuer issuer) =>
      throw UnimplementedError();

  @override
  Future<jwt.JWTKey?> verificationKeyFor(TomOidcIssuer issuer, String token) =>
      throw UnimplementedError();
}

TomSamlSigningCredential _rsa(
  String key,
  String certificate, {
  required bool active,
}) => TomSamlSigningCredential(
  keyId: key,
  privateKey: TomSamlCertificates.privateKeyOf('t', samlFixture(key)),
  certificate: TomSamlCertificates.base64Of(samlFixture(certificate)),
  isActive: active,
);

final _current = _rsa('idp_key.pem', 'idp_cert.pem', active: true);
final _next = _rsa('idp_other_key.pem', 'idp_other_cert.pem', active: false);
final _ec = TomSamlSigningCredential(
  keyId: 'ec',
  privateKey: jwt.ECPrivateKey(samlFixture('sp_ec_key.pem')).key,
  certificate: TomSamlCertificates.base64Of(samlFixture('sp_ec_cert.pem')),
  isActive: true,
);

/// [credential] as it stands after a roll-over made it [active] or not.
TomSamlSigningCredential _as(
  TomSamlSigningCredential credential, {
  required bool active,
}) => TomSamlSigningCredential(
  keyId: credential.keyId,
  privateKey: credential.privateKey,
  certificate: credential.certificate,
  isActive: active,
);

List<String> _certificates(XmlDocument document) => [
  for (final descriptor in document.findAllElements(
    'KeyDescriptor',
    namespaceUri: _md,
  ))
    if (descriptor.getAttribute('use') == 'signing')
      descriptor
          .findAllElements('X509Certificate', namespaceUri: '*')
          .single
          .innerText,
];

void main() {
  late TomStaticSamlIdentityProviderKeys keys;
  late TomStaticSamlIdentityProviderSwitch protocolSwitch;
  late TomSamlIdentityProvider identityProvider;
  late Router router;

  setUp(() {
    keys = TomStaticSamlIdentityProviderKeys({
      'acme': [_current],
      'globex': [_ec],
    });
    protocolSwitch = TomStaticSamlIdentityProviderSwitch();
    identityProvider = TomSamlIdentityProvider(
      issuers: const _Issuers(),
      keys: keys,
      protocolSwitch: protocolSwitch,
      settings: const TomStaticSamlIdentityProviderSettings(
        signedRequestsPerTenant: {'globex': true},
      ),
    );
    router = Router();
    identityProvider.mountRoutes(router);
  });

  Future<Response> get(String segment) => router.call(
    Request(
      'GET',
      Uri.parse('https://id.example.test/t/$segment/saml/metadata'),
    ),
  );

  Future<XmlDocument> metadataOf(String segment) async {
    final response = await get(segment);
    expect(response.statusCode, 200);
    return XmlDocument.parse(await response.readAsString());
  }

  group('the metadata route', () {
    test('IDP-1: answers the tenant\'s metadata as '
        'application/samlmetadata+xml', () async {
      final response = await get('acme-corp');
      expect(response.statusCode, 200);
      expect(
        response.headers['content-type'],
        startsWith('application/samlmetadata+xml'),
      );
      final document = XmlDocument.parse(await response.readAsString());
      final root = document.rootElement;
      expect(root.name.local, 'EntityDescriptor');
      expect(root.name.namespaceUri, _md);
      expect(root.getAttribute('entityID'), _acme.issuer);
      expect(root.getAttribute('ID'), matches(RegExp(r'^_[0-9a-f]{32}$')));
      final validUntil = DateTime.parse(root.getAttribute('validUntil')!);
      expect(
        validUntil.difference(DateTime.now().toUtc()).inHours,
        inInclusiveRange(167, 168),
      );
    });

    test(
      'IDP-2: lists both bindings for the single sign-on and the single '
      'logout service, the NameID formats and the signing certificate',
      () async {
        final document = await metadataOf('acme-corp');
        final descriptor = document
            .findAllElements('IDPSSODescriptor', namespaceUri: _md)
            .single;
        expect(descriptor.getAttribute('WantAuthnRequestsSigned'), 'false');
        expect(
          descriptor.getAttribute('protocolSupportEnumeration'),
          TomSamlNames.protocol,
        );
        Map<String, String> services(String element) => {
          for (final service in descriptor.findElements(
            element,
            namespaceUri: _md,
          ))
            service.getAttribute('Binding')!: service.getAttribute('Location')!,
        };
        expect(services('SingleSignOnService'), {
          TomSamlNames.redirectBinding: '${_acme.issuer}/saml/sso',
          TomSamlNames.postBinding: '${_acme.issuer}/saml/sso',
        });
        expect(services('SingleLogoutService'), {
          TomSamlNames.redirectBinding: '${_acme.issuer}/saml/slo',
          TomSamlNames.postBinding: '${_acme.issuer}/saml/slo',
        });
        expect(
          [
            for (final format in descriptor.findElements(
              'NameIDFormat',
              namespaceUri: _md,
            ))
              format.innerText,
          ],
          [for (final format in TomSamlNameIdFormat.values) format.uri],
        );
        expect(_certificates(document), [_current.certificate]);
      },
    );

    test(
      'IDP-3: WantAuthnRequestsSigned follows the tenant\'s setting',
      () async {
        final document = await metadataOf('globex-inc');
        expect(
          document
              .findAllElements('IDPSSODescriptor', namespaceUri: _md)
              .single
              .getAttribute('WantAuthnRequestsSigned'),
          'true',
        );
      },
    );

    test('IDP-4: is signed as a whole by the active key and verifies with the '
        'published certificate only', () async {
      final document = await metadataOf('acme-corp');
      final signature = TomXmlSignatureVerifier.signatureOf(
        document.rootElement,
      )!;
      // The signature is the EntityDescriptor's first child, as the schema
      // requires, and names the active certificate.
      expect(document.rootElement.childElements.first, same(signature));
      expect(
        signature
            .findAllElements('X509Certificate', namespaceUri: '*')
            .single
            .innerText,
        _current.certificate,
      );
      TomXmlSignatureVerifier([
        for (final certificate in _certificates(document))
          TomSamlCertificates.verificationKeyOf('idp', certificate),
      ]).verifyMessage(document);
      expect(
        () => TomXmlSignatureVerifier([
          TomSamlCertificates.verificationKeyOf(
            'other',
            samlFixture('idp_other_cert.pem'),
          ),
        ]).verifyMessage(document),
        throwsA(
          isA<TomSamlException>().having(
            (e) => e.key,
            'key',
            'saml.signature.invalid',
          ),
        ),
      );
      document
          .findAllElements('SingleSignOnService', namespaceUri: _md)
          .first
          .setAttribute('Location', 'https://evil.example.test/sso');
      expect(
        () => TomXmlSignatureVerifier([
          TomSamlCertificates.verificationKeyOf('idp', _current.certificate),
        ]).verifyMessage(document),
        throwsA(
          isA<TomSamlException>().having(
            (e) => e.key,
            'key',
            'saml.signature.digest_mismatch',
          ),
        ),
      );
    });

    test('IDP-5: an EC signing key signs it ECDSA-SHA256', () async {
      final document = await metadataOf('globex-inc');
      expect(
        document
            .findAllElements(
              'SignatureMethod',
              namespaceUri: TomXmlDsig.namespace,
            )
            .single
            .getAttribute('Algorithm'),
        TomXmlDsig.ecdsaSha256,
      );
      TomXmlSignatureVerifier([
        TomSamlCertificates.verificationKeyOf('idp', _ec.certificate),
      ]).verifyMessage(document);
    });

    test(
      'IDP-6: validates against the OASIS SAML 2.0 metadata schema',
      () async {
        final skip = await xmlSchemaSkipReason();
        if (skip != null) {
          markTestSkipped(skip);
          return;
        }
        keys.keys['acme'] = [_current, _next];
        for (final segment in ['acme-corp', 'globex-inc']) {
          final document = await metadataOf(segment);
          expect(
            await validateMetadataSchema(document.toXmlString()),
            isEmpty,
            reason: segment,
          );
        }
        // The schema check is not vacuous: a metadata document with its single
        // sign-on service removed fails it.
        final broken = await metadataOf('acme-corp');
        for (final service
            in broken
                .findAllElements('SingleSignOnService', namespaceUri: _md)
                .toList()) {
          service.remove();
        }
        expect(await validateMetadataSchema(broken.toXmlString()), isNotEmpty);
      },
    );

    test('IDP-7: a roll-over keeps the old certificate listed for its '
        'overlap, the active key signing', () async {
      // The next key is published before it signs.
      keys.keys['acme'] = [_current, _next];
      var document = await metadataOf('acme-corp');
      expect(_certificates(document), [
        _current.certificate,
        _next.certificate,
      ]);
      TomXmlSignatureVerifier([
        TomSamlCertificates.verificationKeyOf('idp', _current.certificate),
      ]).verifyMessage(document);

      // Rotated: the new key signs, the retired one is still listed.
      keys.keys['acme'] = [
        _as(_current, active: false),
        _as(_next, active: true),
      ];
      document = await metadataOf('acme-corp');
      expect(_certificates(document), [
        _current.certificate,
        _next.certificate,
      ]);
      TomXmlSignatureVerifier([
        TomSamlCertificates.verificationKeyOf('idp', _next.certificate),
      ]).verifyMessage(document);

      // The overlap ends: only the new certificate.
      keys.keys['acme'] = [_as(_next, active: true)];
      expect(_certificates(await metadataOf('acme-corp')), [_next.certificate]);
    });

    test('IDP-8: a switched-off tenant, the emergency switch and an unknown '
        'segment answer 404', () async {
      protocolSwitch.disable('acme');
      expect((await get('acme-corp')).statusCode, 404);
      expect((await get('globex-inc')).statusCode, 200);
      protocolSwitch.enable('acme');
      expect((await get('acme-corp')).statusCode, 200);
      protocolSwitch.enabled = false;
      expect((await get('acme-corp')).statusCode, 404);
      expect((await get('globex-inc')).statusCode, 404);
      protocolSwitch.enabled = true;
      expect((await get('nowhere')).statusCode, 404);
    });

    test('IDP-9: a tenant without an active key answers 503', () async {
      keys.keys['acme'] = [_next];
      expect((await get('acme-corp')).statusCode, 503);
      keys.keys['acme'] = [];
      expect((await get('acme-corp')).statusCode, 503);
    });

    test('IDP-10: the keys are read in the tenant\'s context', () async {
      final seen = <String?>[];
      final spying = TomSamlIdentityProvider(
        issuers: const _Issuers(),
        keys: _Spying(keys, seen),
      );
      final spyRouter = Router();
      spying.mountRoutes(spyRouter);
      await spyRouter.call(
        Request(
          'GET',
          Uri.parse('https://id.example.test/t/acme-corp/saml/metadata'),
        ),
      );
      expect(seen, ['acme']);
    });

    test('IDP-11: it installs as a protocol feature with its OpenAPI path', () {
      TomProtocolFeatures.install([identityProvider]);
      addTearDown(TomProtocolFeatures.reset);
      expect(TomProtocolFeatures.current.single.name, 'saml-identity-provider');
      final paths = identityProvider.openApiPaths;
      expect(paths.keys, {
        '/t/{segment}/saml/metadata',
        '/t/{segment}/saml/sso',
        '/t/{segment}/saml/slo',
        '/t/{segment}/saml/logout',
        '/t/{segment}/saml/start/{provider}',
      });
      expect(
        (paths['/t/{segment}/saml/metadata']!['get']! as Map)['operationId'],
        TomSamlOperations.metadata,
      );
    });

    test('IDP-12: the tenant key store reference answers nothing while no '
        'tenant keys are installed', () async {
      TomSamlTenantKeys.reset();
      expect(
        await const TomTenantSamlIdentityProviderKeys().published(_acme),
        isEmpty,
      );
    });
  });

  group('the service-provider registry', () {
    const provider = TomSamlServiceProvider(
      id: 'wiki',
      entityId: 'https://wiki.example.test/saml',
      applicationId: 'wiki-app',
      assertionConsumerServices: [
        TomSamlEndpoint(
          binding: TomSamlNames.redirectBinding,
          location: 'https://wiki.example.test/acs/redirect',
          index: 0,
        ),
        TomSamlEndpoint(
          binding: TomSamlNames.postBinding,
          location: 'https://wiki.example.test/acs',
          index: 1,
        ),
      ],
      singleLogoutService: TomSamlEndpoint(
        binding: TomSamlNames.redirectBinding,
        location: 'https://wiki.example.test/slo',
      ),
    );

    test('HK-1: a provider\'s defaults', () {
      expect(provider.nameIdFormat, TomSamlNameIdFormat.persistent);
      expect(provider.nameIdAttribute, isNull);
      expect(provider.wantAssertionsSigned, isTrue);
      expect(provider.wantAssertionsEncrypted, isFalse);
      expect(provider.requireSignedRequests, isFalse);
      expect(provider.idpInitiated, isFalse);
      expect(provider.active, isTrue);
      expect(provider.attributeMapping, isEmpty);
      expect(
        provider.singleLogoutService!.binding,
        TomSamlNames.redirectBinding,
      );
    });

    test('HK-2: the assertion consumer services by location and index, and '
        'the default one', () {
      expect(
        provider
            .assertionConsumerService(location: 'https://wiki.example.test/acs')
            ?.index,
        1,
      );
      expect(
        provider.assertionConsumerService(index: 0)?.binding,
        TomSamlNames.redirectBinding,
      );
      expect(
        provider.assertionConsumerService(
          location: 'https://wiki.example.test/acs',
          index: 0,
        ),
        isNull,
      );
      expect(
        provider.assertionConsumerService(location: 'https://evil.test/acs'),
        isNull,
      );
      expect(provider.assertionConsumerService(), isNull);
      // No default marked: the first POST-binding service.
      expect(provider.defaultAssertionConsumerService?.index, 1);
      const marked = TomSamlServiceProvider(
        id: 'm',
        entityId: 'm',
        applicationId: 'a',
        assertionConsumerServices: [
          TomSamlEndpoint(binding: TomSamlNames.postBinding, location: 'a'),
          TomSamlEndpoint(
            binding: TomSamlNames.postBinding,
            location: 'b',
            isDefault: true,
          ),
        ],
      );
      expect(marked.defaultAssertionConsumerService?.location, 'b');
    });

    test('HK-3: its signing certificates give RSA and P-256 keys', () {
      final signing = TomSamlServiceProvider(
        id: 's',
        entityId: 'https://s.example.test',
        applicationId: 'a',
        assertionConsumerServices: const [],
        signingCertificates: [
          samlFixture('sp_cert.pem'),
          samlFixture('sp_ec_cert.pem'),
        ],
      );
      expect(signing.signingKeys, [
        isA<pc.RSAPublicKey>(),
        isA<pc.ECPublicKey>(),
      ]);
    });

    test(
      'HK-4: the memory registry keeps each tenant\'s providers apart',
      () async {
        final registry = TomMemorySamlServiceProviderRegistry()
          ..register(provider, tenant: 'acme');
        expect(
          await registry.byEntityId(_acme, 'https://wiki.example.test/saml'),
          same(provider),
        );
        expect(await registry.byId(_acme, 'wiki'), same(provider));
        expect(await registry.byId(_globex, 'wiki'), isNull);
        expect(await registry.providers(_globex), isEmpty);
        expect(await registry.providers(_acme), [provider]);
        registry.remove('wiki', tenant: 'acme');
        expect(await registry.byEntityId(_acme, provider.entityId), isNull);
      },
    );

    test('HK-5: the NameID formats and their URIs', () {
      expect(
        TomSamlNameIdFormat.parse(
          'urn:oasis:names:tc:SAML:1.1:nameid-format:emailAddress',
        ),
        TomSamlNameIdFormat.emailAddress,
      );
      expect(
        TomSamlNameIdFormat.parse(
          'urn:oasis:names:tc:SAML:2.0:nameid-format:persistent',
        ),
        TomSamlNameIdFormat.persistent,
      );
      expect(TomSamlNameIdFormat.parse('urn:example:other'), isNull);
    });
  });

  group('the other hooks', () {
    test('HK-6: the static switch and settings', () async {
      final switched = TomStaticSamlIdentityProviderSwitch(
        disabledTenants: {'globex'},
      );
      expect(await switched.isEnabled(_acme), isTrue);
      expect(await switched.isEnabled(_globex), isFalse);
      const settings = TomStaticSamlIdentityProviderSettings(
        signedRequestsPerTenant: {'acme': true},
      );
      expect(await settings.requireSignedRequests(_acme), isTrue);
      expect(await settings.requireSignedRequests(_globex), isFalse);
      expect(
        await settings.assertionLifetime(_acme),
        const Duration(minutes: 5),
      );
    });

    test('HK-7: the audit sinks', () async {
      final memory = TomMemorySamlAuditSink();
      await memory.record(
        TomSamlEvent(
          name: 'saml.signOnRefused',
          issuer: _acme.issuer,
          serviceProvider: 'https://wiki.example.test/saml',
          outcome: TomAuditOutcome.denied,
          reason: 'saml.signature.invalid',
        ),
      );
      expect(memory.events.single.reason, 'saml.signature.invalid');

      final trail = TomMemoryAuditSink();
      TomAuditTrail.install(trail);
      addTearDown(TomAuditTrail.uninstall);
      await const TomAuditTrailSamlAuditSink().record(memory.events.single);
      final record = trail.records.single;
      expect(record.target, 'saml.signOnRefused');
      expect(record.targetKey, 'https://wiki.example.test/saml');
      expect(record.outcome, TomAuditOutcome.denied);
      expect(record.detail, contains('reason saml.signature.invalid'));
      expect(record.detail, contains('issuer ${_acme.issuer}'));
    });

    test('HK-8: the rate-limit classes put sign-on and logout in '
        'authentication', () {
      const classes = TomDefaultSamlRateLimitClasses();
      expect(classes.classOf(TomSamlOperations.singleSignOn), 'authentication');
      expect(classes.classOf(TomSamlOperations.singleLogout), 'authentication');
      expect(classes.classOf(TomSamlOperations.metadata), isNull);
      final registry = TomRateLimitOperations(classes.operations());
      expect(registry.all, hasLength(TomSamlOperations.all.length));
      expect(
        registry[TomSamlOperations.singleLogout]?.rateLimitClass,
        'authentication',
      );
    });

    test('HK-9: the user-authentication references', () async {
      final user = TomOidcAuthenticatedUser(
        subject: 'alice',
        authTime: DateTime.utc(2027),
      );
      const wiki = TomSamlServiceProvider(
        id: 'wiki',
        entityId: 'w',
        applicationId: 'wiki-app',
        assertionConsumerServices: [],
      );
      const crm = TomSamlServiceProvider(
        id: 'crm',
        entityId: 'c',
        applicationId: 'crm-app',
        assertionConsumerServices: [],
      );
      final request = TomSamlAuthenticationRequest(
        issuer: _acme,
        serviceProvider: wiki,
        request: Request('GET', Uri.parse('https://id.example.test/')),
      );
      final fixed = TomFixedSamlUserAuthentication(
        user,
        applications: {'wiki-app'},
      );
      expect(
        (await fixed.authenticate(request) as TomOidcSignedIn).user.subject,
        'alice',
      );
      expect(await fixed.mayAccess(_acme, wiki, user), isTrue);
      expect(await fixed.mayAccess(_acme, crm, user), isFalse);
      expect(
        await TomFixedSamlUserAuthentication(user).mayAccess(_acme, crm, user),
        isTrue,
      );
      final callback = TomCallbackSamlUserAuthentication(
        signIn: (r) async => const TomOidcInteractionRefused('access_denied'),
        access: (issuer, provider, user) async => provider.id == 'crm',
      );
      expect(
        await callback.authenticate(request),
        isA<TomOidcInteractionRefused>(),
      );
      expect(await callback.mayAccess(_acme, crm, user), isTrue);
      expect(await callback.mayAccess(_acme, wiki, user), isFalse);
    });

    test(
      'HK-10: attributes only as the provider\'s mapping names them',
      () async {
        const provider = TomSamlServiceProvider(
          id: 'wiki',
          entityId: 'w',
          applicationId: 'a',
          assertionConsumerServices: [],
          attributeMapping: {'email': 'mail', 'groups': 'memberOf'},
        );
        const claims = TomMapSamlClaimsProvider({
          'alice': TomSamlSubjectClaims(
            email: 'alice@example.test',
            claims: {
              'email': 'alice@example.test',
              'groups': ['staff', 'admins'],
              'phone': '+49 30 1234',
            },
          ),
        });
        final user = TomOidcAuthenticatedUser(
          subject: 'alice',
          authTime: DateTime.utc(2027),
        );
        final subject = await claims.claimsFor(_acme, provider, user);
        expect(subject.attributesFor(provider), {
          'mail': ['alice@example.test'],
          'memberOf': ['staff', 'admins'],
        });
        final unknown = await claims.claimsFor(
          _acme,
          provider,
          TomOidcAuthenticatedUser(
            subject: 'bob',
            authTime: DateTime.utc(2027),
          ),
        );
        expect(unknown.attributesFor(provider), isEmpty);
      },
    );

    test('HK-11: the sign-ons of a session', () async {
      final participants = TomMemorySamlParticipants();
      TomSamlParticipant signOn(String provider, String index) =>
          TomSamlParticipant(
            sessionId: 's1',
            serviceProvider: provider,
            nameId: 'n-$provider',
            nameIdFormat: TomSamlNameIdFormat.persistent,
            sessionIndex: index,
            subject: 'alice',
          );
      await participants.record(_acme, signOn('wiki', 'i1'));
      await participants.record(_acme, signOn('crm', 'i2'));
      await participants.record(_acme, signOn('wiki', 'i3'));
      final held = await participants.ofSession(_acme, 's1');
      expect(
        {for (final p in held) p.serviceProvider: p.sessionIndex},
        {'wiki': 'i3', 'crm': 'i2'},
      );
      expect(await participants.ofSession(_globex, 's1'), isEmpty);
      await participants.remove(_acme, 's1', serviceProvider: 'wiki');
      expect(
        [
          for (final p in await participants.ofSession(_acme, 's1'))
            p.serviceProvider,
        ],
        ['crm'],
      );
      await participants.remove(_acme, 's1');
      expect(await participants.ofSession(_acme, 's1'), isEmpty);
    });
  });
}

/// A keys hook that notes the tenant in context at each read.
class _Spying implements TomSamlIdentityProviderKeys {
  _Spying(this.inner, this.seen);

  final TomSamlIdentityProviderKeys inner;
  final List<String?> seen;

  @override
  Future<List<TomSamlSigningCredential>> published(TomOidcIssuer issuer) {
    seen.add(TomTenantContext.currentId);
    return inner.published(issuer);
  }
}
