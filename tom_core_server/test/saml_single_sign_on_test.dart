/// The SAML identity provider's single sign-on service: SP-initiated by the
/// HTTP-Redirect and the HTTP-POST binding, signed and unsigned, with and
/// without encryption; IdP-initiated; every refusal by its key; the NameID
/// formats; and the issued response read by tom_core's own service-provider
/// validator (`TomSamlResponseValidator`) configured from the identity
/// provider's metadata.
library;

import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:pointycastle/export.dart' as pc;
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:xml/xml.dart';

import 'fixtures/saml_test_idp.dart';

const _issuer = TomOidcIssuer(
  tenant: 'acme',
  segment: 'acme-corp',
  issuer: 'https://id.example.test/t/acme-corp',
);
const _sso = 'https://id.example.test/t/acme-corp/saml/sso';
const _spEntityId = 'https://sp.example.test/saml';
const _acs = 'https://sp.example.test/saml/acs';

class _Issuers implements TomOidcIssuerResolver {
  const _Issuers();

  @override
  Future<TomOidcIssuer?> resolve(String segment) async =>
      segment == _issuer.segment ? _issuer : null;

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

final _spKey = TomSamlCertificates.privateKeyOf(
  'sp',
  samlFixture('sp_key.pem'),
);
final _spEcKey = jwt.ECPrivateKey(samlFixture('sp_ec_key.pem')).key;
final _otherKey = TomSamlCertificates.privateKeyOf(
  'other',
  samlFixture('idp_other_key.pem'),
);

final _alice = TomOidcAuthenticatedUser(
  subject: 'alice-account-42',
  authTime: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
  amr: const ['pwd', 'otp'],
  sessionId: 'session-1',
);

const _claims = TomMapSamlClaimsProvider({
  'alice-account-42': TomSamlSubjectClaims(
    email: 'alice@example.test',
    claims: {
      'email': 'alice@example.test',
      'name': 'Alice Example',
      'groups': ['staff', 'admins'],
      'employeeNumber': 'E-1001',
      'phone': '+49 30 1234',
    },
  ),
});

TomSamlServiceProvider _provider({
  String id = 'wiki',
  String entityId = _spEntityId,
  String acs = _acs,
  TomSamlNameIdFormat nameIdFormat = TomSamlNameIdFormat.persistent,
  String? nameIdAttribute,
  bool requireSignedRequests = false,
  bool wantAssertionsEncrypted = false,
  bool wantAssertionsSigned = true,
  bool wantResponsesSigned = false,
  bool idpInitiated = false,
  bool active = true,
  String applicationId = 'wiki-app',
}) => TomSamlServiceProvider(
  id: id,
  entityId: entityId,
  applicationId: applicationId,
  assertionConsumerServices: [
    TomSamlEndpoint(binding: TomSamlNames.postBinding, location: acs, index: 0),
    TomSamlEndpoint(
      binding: TomSamlNames.redirectBinding,
      location: '$acs/redirect',
      index: 1,
    ),
  ],
  signingCertificates: [
    samlFixture('sp_cert.pem'),
    samlFixture('sp_ec_cert.pem'),
  ],
  encryptionCertificates: [samlFixture('sp_cert.pem')],
  nameIdFormat: nameIdFormat,
  nameIdAttribute: nameIdAttribute,
  attributeMapping: const {'email': 'mail', 'groups': 'memberOf'},
  requireSignedRequests: requireSignedRequests,
  wantAssertionsEncrypted: wantAssertionsEncrypted,
  wantAssertionsSigned: wantAssertionsSigned,
  wantResponsesSigned: wantResponsesSigned,
  idpInitiated: idpInitiated,
  active: active,
);

/// The `AuthnRequest` tom_core's own service provider sends the identity
/// provider, with [id], issued [age] ago.
String _authnRequest({
  String id = '_req1',
  Duration age = Duration.zero,
  String? destination = _sso,
  String entityId = _spEntityId,
  String acs = _acs,
  String extraAttributes = '',
  String inner = '',
}) {
  final instant = DateTime.now().toUtc().subtract(age);
  return '<samlp:AuthnRequest xmlns:samlp="${TomSamlNames.protocol}" '
      'xmlns:saml="${TomSamlNames.assertion}" ID="$id" Version="2.0" '
      'IssueInstant="${instant.toIso8601String().substring(0, 19)}Z"'
      '${destination == null ? '' : ' Destination="$destination"'} '
      'AssertionConsumerServiceURL="$acs" '
      'ProtocolBinding="${TomSamlNames.postBinding}"$extraAttributes>'
      '<saml:Issuer>$entityId</saml:Issuer>$inner'
      '</samlp:AuthnRequest>';
}

/// What the identity provider posted: the form's action, its fields.
class _Posted {
  _Posted(this.response, this.html);

  final Response response;
  final String html;

  String? field(String name) => RegExp(
    'name="$name" value="([^"]*)"',
  ).firstMatch(html)?.group(1)?.replaceAll('&amp;', '&');

  String? get action => RegExp('action="([^"]*)"').firstMatch(html)?.group(1);

  String? get samlResponse => field('SAMLResponse');

  XmlDocument get document =>
      XmlDocument.parse(utf8.decode(base64.decode(samlResponse!)));
}

void main() {
  late TomMemorySamlServiceProviderRegistry registry;
  late TomMemorySamlAuditSink audit;
  late TomMemorySamlParticipants participants;
  late TomSamlIdentityProvider identityProvider;
  late Router router;
  late TomSamlUserAuthentication users;

  TomSamlIdentityProvider build({
    TomSamlUserAuthentication? authentication,
    TomSamlNameIdSecrets? secrets,
    bool withSecrets = true,
    TomSamlIdentityProviderSettings settings =
        const TomStaticSamlIdentityProviderSettings(),
  }) => TomSamlIdentityProvider(
    issuers: const _Issuers(),
    serviceProviders: registry,
    keys: TomStaticSamlIdentityProviderKeys({
      'acme': [
        TomSamlSigningCredential(
          keyId: 'idp',
          privateKey: TomSamlCertificates.privateKeyOf(
            'idp',
            samlFixture('idp_key.pem'),
          ),
          certificate: TomSamlCertificates.base64Of(
            samlFixture('idp_cert.pem'),
          ),
          isActive: true,
        ),
      ],
    }),
    audit: audit,
    participants: participants,
    userAuthentication: authentication ?? users,
    claims: _claims,
    nameIdSecrets: withSecrets
        ? secrets ?? TomDerivedSamlNameIdSecrets(List.filled(32, 7))
        : null,
    settings: settings,
  );

  void mount(TomSamlIdentityProvider provider) {
    identityProvider = provider;
    router = Router();
    provider.mountRoutes(router);
  }

  setUp(() {
    registry = TomMemorySamlServiceProviderRegistry()
      ..register(_provider(), tenant: 'acme');
    audit = TomMemorySamlAuditSink();
    participants = TomMemorySamlParticipants();
    users = TomFixedSamlUserAuthentication(_alice);
    mount(build());
  });

  Future<_Posted> redirect(
    String xml, {
    pc.PrivateKey? key,
    String? relayState = 'rs-1',
    String Function(String query)? alter,
  }) async {
    var query = TomSamlRedirectBinding.encode(
      xml,
      kind: TomSamlMessageKind.request,
      relayState: relayState,
      signingKey: key,
    );
    if (alter != null) query = alter(query);
    final response = await router.call(
      Request('GET', Uri.parse('$_sso?$query')),
    );
    return _Posted(response, await response.readAsString());
  }

  Future<_Posted> post(
    String xml, {
    pc.PrivateKey? key,
    String? relayState = 'rs-1',
  }) async {
    var message = xml;
    if (key != null) {
      final document = XmlDocument.parse(xml);
      TomXmlSignatureVerifier.signEnveloped(document.rootElement, key);
      message = document.toXmlString();
    }
    final body =
        'SAMLRequest=${Uri.encodeQueryComponent(base64.encode(utf8.encode(message)))}'
        '${relayState == null ? '' : '&RelayState=${Uri.encodeQueryComponent(relayState)}'}';
    final response = await router.call(
      Request(
        'POST',
        Uri.parse(_sso),
        body: body,
        headers: {'content-type': 'application/x-www-form-urlencoded'},
      ),
    );
    return _Posted(response, await response.readAsString());
  }

  Future<_Posted> start(String provider, {String? relayState}) async {
    final response = await router.call(
      Request(
        'GET',
        Uri.parse(
          'https://id.example.test/t/acme-corp/saml/start/$provider'
          '${relayState == null ? '' : '?RelayState=$relayState'}',
        ),
      ),
    );
    return _Posted(response, await response.readAsString());
  }

  /// tom_core's own service provider, configured from the identity
  /// provider's metadata.
  Future<TomSamlResponseValidator> serviceProvider({
    bool decrypt = false,
  }) async {
    final metadata = (await identityProvider.metadata(_issuer))!.toXmlString();
    final config = TomSamlProviderConfig.fromMap('tom-idp', {
      'spEntityId': _spEntityId,
      'acsUrl': _acs,
      'redirectUri': 'https://sp.example.test/after',
    }, metadata: TomSamlIdpMetadata.parse('tom-idp', metadata));
    return TomSamlResponseValidator(
      config,
      decryptionKeys: decrypt ? [_spKey] : const [],
    );
  }

  Future<TomExternalIdentity> accepted(
    _Posted posted, {
    String requestId = '_req1',
    bool decrypt = false,
  }) async {
    expect(posted.response.statusCode, 200, reason: posted.html);
    expect(posted.action, _acs);
    return (await serviceProvider(decrypt: decrypt)).validate(
      posted.samlResponse!,
      requestId: requestId,
      now: DateTime.now().toUtc(),
    );
  }

  void expectPageRefusal(_Posted posted, String key) {
    expect(posted.response.statusCode, 400, reason: posted.html);
    expect(posted.samlResponse, isNull, reason: 'nothing is posted');
    expect(posted.html, contains(key));
    expect(audit.events.last.name, 'saml.signOnRefused');
    expect(audit.events.last.reason, key);
  }

  void expectStatus(_Posted posted, String second, String key) {
    expect(posted.response.statusCode, 200);
    final document = posted.document;
    expect(document.findAllElements('Assertion', namespaceUri: '*'), isEmpty);
    final codes = [
      for (final code in document.findAllElements(
        'StatusCode',
        namespaceUri: TomSamlNames.protocol,
      ))
        code.getAttribute('Value'),
    ];
    expect(codes.last, second);
    expect(audit.events.last.reason, key);
    TomXmlSignatureVerifier([
      TomSamlCertificates.verificationKeyOf('idp', samlFixture('idp_cert.pem')),
    ]).verifyMessage(document);
  }

  group('SP-initiated', () {
    test('SSO-1: by the Redirect binding, unsigned: one signed assertion the '
        'service provider accepts, posted with the RelayState', () async {
      final posted = await redirect(_authnRequest());
      final identity = await accepted(posted);
      expect(identity.issuer, _issuer.issuer);
      expect(identity.subject, isNot(_alice.subject));
      expect(identity.claims['mail'], 'alice@example.test');
      expect(identity.claims['memberOf'], ['staff', 'admins']);
      expect(identity.claims.containsKey('phone'), isFalse);
      expect(posted.field('RelayState'), 'rs-1');
      expect(audit.events.last.name, 'saml.signOn');
      expect(audit.events.last.subject, _alice.subject);
    });

    test(
      'SSO-2: by the Redirect binding, signed with RSA and with ECDSA',
      () async {
        await accepted(await redirect(_authnRequest(), key: _spKey));
        await accepted(
          await redirect(_authnRequest(id: '_req2'), key: _spEcKey),
          requestId: '_req2',
        );
      },
    );

    test('SSO-3: by the POST binding, unsigned and signed', () async {
      await accepted(await post(_authnRequest()));
      await accepted(
        await post(_authnRequest(id: '_req2'), key: _spKey),
        requestId: '_req2',
      );
      await accepted(
        await post(_authnRequest(id: '_req3'), key: _spEcKey),
        requestId: '_req3',
      );
    });

    test(
      'SSO-4: encrypted to the provider\'s certificate where it wants it',
      () async {
        registry.register(
          _provider(wantAssertionsEncrypted: true),
          tenant: 'acme',
        );
        final posted = await redirect(_authnRequest(), key: _spKey);
        expect(
          posted.document.findAllElements(
            'EncryptedAssertion',
            namespaceUri: TomSamlNames.assertion,
          ),
          hasLength(1),
        );
        expect(
          posted.document.findAllElements(
            'Assertion',
            namespaceUri: TomSamlNames.assertion,
          ),
          isEmpty,
        );
        final identity = await accepted(posted, decrypt: true);
        expect(identity.claims['mail'], 'alice@example.test');
      },
    );

    test('SSO-5: the response and its one assertion', () async {
      final posted = await redirect(_authnRequest());
      expect(posted.response.headers['cache-control'], 'no-store');
      final csp = posted.response.headers['content-security-policy']!;
      expect(csp, contains("default-src 'none'"));
      expect(csp, contains('form-action $_acs'));
      expect(csp, contains("script-src 'sha256-"));
      final response = posted.document.rootElement;
      expect(response.getAttribute('InResponseTo'), '_req1');
      expect(response.getAttribute('Destination'), _acs);
      final assertions = posted.document
          .findAllElements('Assertion', namespaceUri: TomSamlNames.assertion)
          .toList();
      expect(assertions, hasLength(1));
      final assertion = assertions.single;
      // The assertion is signed, the response not (the default).
      expect(TomXmlSignatureVerifier.signatureOf(assertion), isNotNull);
      expect(TomXmlSignatureVerifier.signatureOf(response), isNull);
      String attribute(String element, String name) => assertion
          .findAllElements(element, namespaceUri: TomSamlNames.assertion)
          .single
          .getAttribute(name)!;
      expect(attribute('SubjectConfirmationData', 'Recipient'), _acs);
      expect(attribute('SubjectConfirmationData', 'InResponseTo'), '_req1');
      expect(
        assertion
            .findAllElements('Audience', namespaceUri: TomSamlNames.assertion)
            .single
            .innerText,
        _spEntityId,
      );
      final notBefore = DateTime.parse(attribute('Conditions', 'NotBefore'));
      final notOnOrAfter = DateTime.parse(
        attribute('Conditions', 'NotOnOrAfter'),
      );
      expect(
        notOnOrAfter.difference(notBefore),
        lessThanOrEqualTo(const Duration(minutes: 5)),
      );
      expect(
        assertion
            .findAllElements(
              'AuthnContextClassRef',
              namespaceUri: TomSamlNames.assertion,
            )
            .single
            .innerText,
        TomSamlAuthnContext.multiFactor,
      );
      final sessionIndex = attribute('AuthnStatement', 'SessionIndex');
      // The sign-on is recorded with the session, for single logout.
      final held = await participants.ofSession(_issuer, 'session-1');
      expect(held.single.serviceProvider, 'wiki');
      expect(held.single.sessionIndex, sessionIndex);
      expect(
        held.single.nameId,
        assertion
            .findAllElements('NameID', namespaceUri: TomSamlNames.assertion)
            .single
            .innerText,
      );
    });

    test('SSO-6: the response is signed where asked, and always when its '
        'assertion is not', () async {
      registry.register(_provider(wantResponsesSigned: true), tenant: 'acme');
      var document = (await redirect(_authnRequest())).document;
      expect(
        TomXmlSignatureVerifier.signatureOf(document.rootElement),
        isNotNull,
      );
      registry.register(_provider(wantAssertionsSigned: false), tenant: 'acme');
      final posted = await redirect(_authnRequest(id: '_req2'));
      document = posted.document;
      expect(
        TomXmlSignatureVerifier.signatureOf(document.rootElement),
        isNotNull,
      );
      expect(
        TomXmlSignatureVerifier.signatureOf(
          document
              .findAllElements(
                'Assertion',
                namespaceUri: TomSamlNames.assertion,
              )
              .single,
        ),
        isNull,
      );
      await accepted(posted, requestId: '_req2');
    });
  });

  group('refused with the error page, nothing posted', () {
    test('SSO-R1: an unknown provider', () async {
      expectPageRefusal(
        await redirect(_authnRequest(entityId: 'https://evil.example.test')),
        'saml.sso.unknown_provider',
      );
    });

    test('SSO-R2: a disabled provider, a disabled application', () async {
      registry.register(_provider(active: false), tenant: 'acme');
      expectPageRefusal(
        await redirect(_authnRequest()),
        'saml.sso.provider_disabled',
      );
      registry
        ..register(_provider(), tenant: 'acme')
        ..disableApplication('wiki-app', tenant: 'acme');
      expectPageRefusal(
        await redirect(_authnRequest()),
        'saml.sso.application_disabled',
      );
    });

    test('SSO-R3: an assertion consumer service not registered, by URL or '
        'index, or of the Redirect binding', () async {
      expectPageRefusal(
        await redirect(_authnRequest(acs: 'https://evil.example.test/acs')),
        'saml.sso.unknown_acs',
      );
      final byIndex =
          '<samlp:AuthnRequest xmlns:samlp="${TomSamlNames.protocol}" '
          'xmlns:saml="${TomSamlNames.assertion}" ID="_i" Version="2.0" '
          'IssueInstant="${DateTime.now().toUtc().toIso8601String().substring(0, 19)}Z" '
          'Destination="$_sso" AssertionConsumerServiceIndex="7">'
          '<saml:Issuer>$_spEntityId</saml:Issuer></samlp:AuthnRequest>';
      expectPageRefusal(await redirect(byIndex), 'saml.sso.unknown_acs');
      expectPageRefusal(
        await redirect(_authnRequest(acs: '$_acs/redirect')),
        'saml.sso.unsupported_binding',
      );
    });

    test('SSO-R4: a missing signature where the provider or the tenant '
        'requires one', () async {
      registry.register(_provider(requireSignedRequests: true), tenant: 'acme');
      expectPageRefusal(
        await redirect(_authnRequest()),
        'saml.signature.missing',
      );
      expectPageRefusal(await post(_authnRequest()), 'saml.signature.missing');
      registry.register(_provider(), tenant: 'acme');
      mount(
        build(
          settings: const TomStaticSamlIdentityProviderSettings(
            signedRequests: true,
          ),
        ),
      );
      expectPageRefusal(
        await redirect(_authnRequest()),
        'saml.signature.missing',
      );
      await accepted(await redirect(_authnRequest(), key: _spKey));
    });

    test('SSO-R5: a signature that does not verify, required or not', () async {
      expectPageRefusal(
        await redirect(_authnRequest(), key: _otherKey),
        'saml.signature.invalid',
      );
      expectPageRefusal(
        await post(_authnRequest(), key: _otherKey),
        'saml.signature.invalid',
      );
      // A changed RelayState breaks the query signature.
      expectPageRefusal(
        await redirect(
          _authnRequest(),
          key: _spKey,
          alter: (query) =>
              query.replaceFirst('RelayState=rs-1', 'RelayState=x'),
        ),
        'saml.signature.invalid',
      );
    });

    test('SSO-R6: a replayed request', () async {
      await accepted(await redirect(_authnRequest(), key: _spKey));
      expectPageRefusal(
        await redirect(_authnRequest(), key: _spKey),
        'saml.sso.replayed',
      );
      expectPageRefusal(await post(_authnRequest()), 'saml.sso.replayed');
    });

    test('SSO-R7: an IssueInstant outside the request lifetime and the clock '
        'skew', () async {
      expectPageRefusal(
        await redirect(_authnRequest(age: const Duration(minutes: 10))),
        'saml.sso.stale',
      );
      expectPageRefusal(
        await redirect(_authnRequest(age: const Duration(minutes: -5))),
        'saml.sso.stale',
      );
    });

    test('SSO-R8: a Destination that is not this endpoint; none on a signed '
        'request', () async {
      expectPageRefusal(
        await redirect(
          _authnRequest(
            destination: 'https://id.example.test/t/other/saml/sso',
          ),
        ),
        'saml.sso.wrong_destination',
      );
      expectPageRefusal(
        await redirect(_authnRequest(destination: null), key: _spKey),
        'saml.sso.wrong_destination',
      );
      await accepted(await redirect(_authnRequest(destination: null)));
    });

    test('SSO-R9: a malformed request: a document type, no issuer, another '
        'protocol binding', () async {
      expectPageRefusal(
        await post('<!DOCTYPE x>${_authnRequest()}'),
        'saml.request.doctype',
      );
      expectPageRefusal(
        await post(
          _authnRequest().replaceFirst(
            '<saml:Issuer>$_spEntityId</saml:Issuer>',
            '',
          ),
        ),
        'saml.sso.missing_issuer',
      );
      expectPageRefusal(
        await post(
          _authnRequest().replaceFirst(
            TomSamlNames.postBinding,
            TomSamlNames.redirectBinding,
          ),
        ),
        'saml.sso.unsupported_binding',
      );
    });

    test('SSO-R10: without user authentication or NameID secret', () async {
      mount(
        TomSamlIdentityProvider(
          issuers: const _Issuers(),
          serviceProviders: registry,
          keys: identityProvider.keys,
          audit: audit,
        ),
      );
      expectPageRefusal(
        await redirect(_authnRequest()),
        'saml.sso.not_configured',
      );
      mount(build(withSecrets: false));
      expectPageRefusal(
        await redirect(_authnRequest(id: '_req2')),
        'saml.sso.no_name_id_secret',
      );
      mount(
        TomSamlIdentityProvider(
          issuers: const _Issuers(),
          serviceProviders: registry,
          keys: TomStaticSamlIdentityProviderKeys({'acme': []}),
          audit: audit,
          userAuthentication: users,
        ),
      );
      expectPageRefusal(
        await redirect(_authnRequest(id: '_req3')),
        'saml.sso.no_signing_key',
      );
    });

    test('SSO-R12: a request without ID; encrypted assertions wanted '
        'without an encryption certificate', () async {
      expectPageRefusal(
        await redirect(_authnRequest().replaceFirst('ID="_req1" ', '')),
        'saml.sso.missing_id',
      );
      registry.register(
        TomSamlServiceProvider(
          id: 'wiki',
          entityId: _spEntityId,
          applicationId: 'wiki-app',
          assertionConsumerServices: const [
            TomSamlEndpoint(
              binding: TomSamlNames.postBinding,
              location: _acs,
              index: 0,
            ),
          ],
          wantAssertionsEncrypted: true,
        ),
        tenant: 'acme',
      );
      expectPageRefusal(
        await redirect(_authnRequest()),
        'saml.sso.no_encryption_certificate',
      );
    });

    test('SSO-R11: a switched-off tenant answers 404', () async {
      mount(
        TomSamlIdentityProvider(
          issuers: const _Issuers(),
          serviceProviders: registry,
          protocolSwitch: TomStaticSamlIdentityProviderSwitch(enabled: false),
        ),
      );
      expect((await redirect(_authnRequest())).response.statusCode, 404);
    });
  });

  group('refused with a SAML status posted to the provider', () {
    test('SSO-S1: no access to the application is RequestDenied', () async {
      users = TomFixedSamlUserAuthentication(_alice, applications: {'crm'});
      mount(build());
      expectStatus(
        await redirect(_authnRequest()),
        TomSamlStatus.requestDenied,
        'saml.sso.access_denied',
      );
    });

    test('SSO-S2: IsPassive where the user must interact is NoPassive; '
        'without IsPassive the sign-in page is answered', () async {
      users = TomCallbackSamlUserAuthentication(
        signIn: (request) async => TomOidcInteractionRequired(
          Response.found('https://id.example.test/login'),
        ),
        access: (issuer, provider, user) async => true,
      );
      mount(build());
      expectStatus(
        await redirect(_authnRequest(extraAttributes: ' IsPassive="true"')),
        TomSamlStatus.noPassive,
        'saml.sso.no_passive',
      );
      final page = await redirect(_authnRequest(id: '_req2'));
      expect(page.response.statusCode, 302);
      expect(
        page.response.headers['location'],
        'https://id.example.test/login',
      );
    });

    test('SSO-S3: a refused sign-in is AuthnFailed; ForceAuthn reaches the '
        'hook', () async {
      final seen = <bool>[];
      users = TomCallbackSamlUserAuthentication(
        signIn: (request) async {
          seen.add(request.forceAuthn);
          return const TomOidcInteractionRefused('access_denied');
        },
        access: (issuer, provider, user) async => true,
      );
      mount(build());
      expectStatus(
        await redirect(_authnRequest(extraAttributes: ' ForceAuthn="true"')),
        TomSamlStatus.authnFailed,
        'saml.sso.authn_failed',
      );
      expect(seen, [true]);
    });

    test('SSO-S4: a NameIDPolicy the provider is not registered for', () async {
      expectStatus(
        await redirect(
          _authnRequest(
            inner:
                '<samlp:NameIDPolicy Format="${TomSamlNameIdFormat.transient.uri}"/>',
          ),
        ),
        TomSamlStatus.invalidNameIdPolicy,
        'saml.sso.name_id_policy',
      );
    });

    test('SSO-S5: a NameID the user has no value for', () async {
      users = TomFixedSamlUserAuthentication(
        TomOidcAuthenticatedUser(subject: 'bob', authTime: DateTime.now()),
      );
      registry.register(
        _provider(nameIdFormat: TomSamlNameIdFormat.emailAddress),
        tenant: 'acme',
      );
      mount(build());
      expectStatus(
        await redirect(_authnRequest()),
        TomSamlStatus.invalidNameIdPolicy,
        'saml.sso.name_id_unavailable',
      );
    });
  });

  group('IdP-initiated', () {
    test(
      'SSO-I1: an unsolicited response where the provider takes it',
      () async {
        registry.register(_provider(idpInitiated: true), tenant: 'acme');
        final posted = await start('wiki', relayState: 'home');
        expect(posted.response.statusCode, 200);
        expect(posted.action, _acs);
        expect(posted.field('RelayState'), 'home');
        final document = posted.document;
        expect(document.rootElement.getAttribute('InResponseTo'), isNull);
        final assertion = document
            .findAllElements('Assertion', namespaceUri: TomSamlNames.assertion)
            .single;
        expect(
          assertion
              .findAllElements(
                'SubjectConfirmationData',
                namespaceUri: TomSamlNames.assertion,
              )
              .single
              .getAttribute('InResponseTo'),
          isNull,
        );
        TomXmlSignatureVerifier([
          TomSamlCertificates.verificationKeyOf(
            'idp',
            samlFixture('idp_cert.pem'),
          ),
        ]).verify(assertion, document);
        expect(audit.events.last.detail, 'idp-initiated');
      },
    );

    test('SSO-I2: refused where IdP-initiated sign-on is off, and for an '
        'unknown provider', () async {
      expectPageRefusal(await start('wiki'), 'saml.sso.idp_initiated_off');
      expectPageRefusal(await start('nobody'), 'saml.sso.unknown_provider');
    });
  });

  group('the NameID formats', () {
    Future<String> nameIdFor(TomSamlServiceProvider provider, String id) async {
      registry.register(provider, tenant: 'acme');
      final posted = await redirect(
        _authnRequest(id: id, entityId: provider.entityId, acs: _acs),
      );
      return posted.document
          .findAllElements('NameID', namespaceUri: TomSamlNames.assertion)
          .single
          .innerText;
    }

    test('SSO-N1: persistent is stable per provider, different between '
        'providers, and never the account id', () async {
      final first = await nameIdFor(_provider(), '_a');
      final again = await nameIdFor(_provider(), '_b');
      final other = await nameIdFor(
        _provider(id: 'crm', entityId: 'https://crm.example.test/saml'),
        '_c',
      );
      expect(first, again);
      expect(first, isNot(other));
      expect(first, isNot(contains(_alice.subject)));
      expect(
        first,
        TomSamlNameIds.persistent(
          await TomDerivedSamlNameIdSecrets(
            List.filled(32, 7),
          ).secretFor(_issuer),
          _alice.subject,
          _spEntityId,
        ),
      );
    });

    test('SSO-N2: transient differs per sign-on; emailAddress is the verified '
        'address; unspecified the named attribute', () async {
      final transient = _provider(nameIdFormat: TomSamlNameIdFormat.transient);
      expect(
        await nameIdFor(transient, '_a'),
        isNot(await nameIdFor(transient, '_b')),
      );
      expect(
        await nameIdFor(
          _provider(nameIdFormat: TomSamlNameIdFormat.emailAddress),
          '_c',
        ),
        'alice@example.test',
      );
      expect(
        await nameIdFor(
          _provider(
            nameIdFormat: TomSamlNameIdFormat.unspecified,
            nameIdAttribute: 'employeeNumber',
          ),
          '_d',
        ),
        'E-1001',
      );
    });

    test('SSO-N3: the authentication context of the sign-in', () {
      TomOidcAuthenticatedUser user(List<String> amr, [String? acr]) =>
          TomOidcAuthenticatedUser(
            subject: 's',
            authTime: DateTime.now(),
            amr: amr,
            acr: acr,
          );
      expect(
        TomSamlAuthnContext.classOf(user(['pwd'])),
        TomSamlAuthnContext.passwordProtectedTransport,
      );
      expect(
        TomSamlAuthnContext.classOf(user(['pwd', 'hwk'])),
        TomSamlAuthnContext.multiFactor,
      );
      expect(
        TomSamlAuthnContext.classOf(user([])),
        TomSamlAuthnContext.unspecified,
      );
      expect(
        TomSamlAuthnContext.classOf(user(['pwd'], 'urn:example:acr')),
        'urn:example:acr',
      );
    });
  });
}
