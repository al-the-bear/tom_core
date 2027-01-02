/// The SAML identity provider's single logout service, front-channel in both
/// directions (BQ-510 (a)): SP-initiated by either binding, the other
/// providers of the session reached in turn, the session ended and the first
/// provider answered; IdP-initiated from the application's sign-out; the
/// chain carried on by a second instance sharing the protocol state; every
/// refusal by its key.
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
const _base = 'https://id.example.test/t/acme-corp/saml';
const _slo = '$_base/slo';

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
final _idpPublic = TomSamlCertificates.verificationKeyOf(
  'idp',
  samlFixture('idp_cert.pem'),
);

/// A provider `<name>` at `https://<name>.example.test`, with its single
/// logout service by [sloBinding] (none when `null`).
TomSamlServiceProvider _provider(
  String name, {
  String? sloBinding,
  bool requireSignedRequests = false,
}) => TomSamlServiceProvider(
  id: name,
  entityId: 'https://$name.example.test/saml',
  applicationId: '$name-app',
  assertionConsumerServices: [
    TomSamlEndpoint(
      binding: TomSamlNames.postBinding,
      location: 'https://$name.example.test/acs',
      index: 0,
    ),
  ],
  signingCertificates: [
    samlFixture('sp_cert.pem'),
    samlFixture('sp_ec_cert.pem'),
  ],
  singleLogoutService: sloBinding == null
      ? null
      : TomSamlEndpoint(
          binding: sloBinding,
          location: 'https://$name.example.test/slo',
        ),
  requireSignedRequests: requireSignedRequests,
);

String _instant([Duration age = Duration.zero]) =>
    '${DateTime.now().toUtc().subtract(age).toIso8601String().substring(0, 19)}Z';

/// A provider's `LogoutRequest` about [nameId] and [sessionIndex].
String _logoutRequest(
  String provider,
  String nameId, {
  String? sessionIndex,
  String id = '_lr1',
  Duration age = Duration.zero,
  String? destination = _slo,
  bool withIssuer = true,
}) =>
    '<samlp:LogoutRequest xmlns:samlp="${TomSamlNames.protocol}" '
    'xmlns:saml="${TomSamlNames.assertion}" ID="$id" Version="2.0" '
    'IssueInstant="${_instant(age)}"'
    '${destination == null ? '' : ' Destination="$destination"'}>'
    '${withIssuer ? '<saml:Issuer>https://$provider.example.test/saml</saml:Issuer>' : ''}'
    '<saml:NameID>$nameId</saml:NameID>'
    '${sessionIndex == null ? '' : '<samlp:SessionIndex>$sessionIndex</samlp:SessionIndex>'}'
    '</samlp:LogoutRequest>';

/// A provider's `LogoutResponse` to [inResponseTo] with [status].
String _logoutResponse(
  String provider,
  String inResponseTo, {
  String status = 'urn:oasis:names:tc:SAML:2.0:status:Success',
}) =>
    '<samlp:LogoutResponse xmlns:samlp="${TomSamlNames.protocol}" '
    'xmlns:saml="${TomSamlNames.assertion}" ID="_resp-$provider" '
    'Version="2.0" IssueInstant="${_instant()}" Destination="$_slo" '
    'InResponseTo="$inResponseTo">'
    '<saml:Issuer>https://$provider.example.test/saml</saml:Issuer>'
    '<samlp:Status><samlp:StatusCode Value="$status"/></samlp:Status>'
    '</samlp:LogoutResponse>';

/// What the identity provider sent through the browser.
class _Sent {
  _Sent(this.response, this.body);

  final Response response;
  final String body;

  bool get isRedirect => response.statusCode == 302;

  /// Where it goes: the redirect's address without the query, or the form's
  /// action.
  String get destination => isRedirect
      ? response.headers['location']!.split('?').first
      : RegExp('action="([^"]*)"').firstMatch(body)!.group(1)!;

  String? get _query =>
      isRedirect ? Uri.parse(response.headers['location']!).query : null;

  String? field(String name) => RegExp(
    'name="$name" value="([^"]*)"',
  ).firstMatch(body)?.group(1)?.replaceAll('&amp;', '&');

  /// The message, its signature verified against the identity provider's
  /// certificate (the query's, or the enveloped one).
  XmlDocument message(TomSamlMessageKind kind) {
    if (isRedirect) {
      TomSamlRedirectBinding.verifySignature(_query!, [_idpPublic]);
      return TomSamlRedirectBinding.read(_query!, kind: kind);
    }
    final document = XmlDocument.parse(
      utf8.decode(base64.decode(field(kind.parameter)!)),
    );
    TomXmlSignatureVerifier([_idpPublic]).verifyMessage(document);
    return document;
  }

  String? get relayState => isRedirect
      ? TomSamlRedirectBinding.parameter(_query!, 'RelayState')
      : field('RelayState');
}

String? _statusOf(XmlDocument document, {bool second = false}) {
  final codes = [
    for (final code in document.findAllElements(
      'StatusCode',
      namespaceUri: TomSamlNames.protocol,
    ))
      code.getAttribute('Value'),
  ];
  return second ? (codes.length > 1 ? codes[1] : null) : codes.first;
}

void main() {
  late TomMemorySamlServiceProviderRegistry registry;
  late TomMemorySamlAuditSink audit;
  late TomMemorySamlParticipants participants;
  late TomMemoryProtocolStateStore protocolState;
  late TomMemorySessionStore sessionStore;
  late TomSessions sessions;
  late String sessionId;
  late Router router;

  TomSamlIdentityProvider build() => TomSamlIdentityProvider(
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
    protocolState: protocolState,
    sessions: sessions,
    userAuthentication: TomFixedSamlUserAuthentication(
      TomOidcAuthenticatedUser(
        subject: 'alice',
        authTime: DateTime.now().toUtc(),
        amr: const ['pwd'],
        sessionId: sessionId,
      ),
    ),
    nameIdSecrets: TomDerivedSamlNameIdSecrets(List.filled(32, 3)),
  );

  Router routerOf(TomSamlIdentityProvider provider) {
    final router = Router();
    provider.mountRoutes(router);
    return router;
  }

  /// Signs alice on to [provider] through the single sign-on service; answers
  /// her recorded sign-on.
  Future<TomSamlParticipant> signOn(String provider) async {
    final request =
        '<samlp:AuthnRequest xmlns:samlp="${TomSamlNames.protocol}" '
        'xmlns:saml="${TomSamlNames.assertion}" ID="_sso-$provider" '
        'Version="2.0" IssueInstant="${_instant()}" '
        'Destination="$_base/sso">'
        '<saml:Issuer>https://$provider.example.test/saml</saml:Issuer>'
        '</samlp:AuthnRequest>';
    final query = TomSamlRedirectBinding.encode(
      request,
      kind: TomSamlMessageKind.request,
      signingKey: _spKey,
    );
    final response = await router.call(
      Request('GET', Uri.parse('$_base/sso?$query')),
    );
    expect(response.statusCode, 200, reason: await response.readAsString());
    return (await participants.ofSession(
      _issuer,
      sessionId,
    )).singleWhere((p) => p.serviceProvider == provider);
  }

  setUp(() async {
    registry = TomMemorySamlServiceProviderRegistry()
      ..register(
        _provider('wiki', sloBinding: TomSamlNames.redirectBinding),
        tenant: 'acme',
      )
      ..register(
        _provider('crm', sloBinding: TomSamlNames.postBinding),
        tenant: 'acme',
      )
      ..register(_provider('files'), tenant: 'acme');
    audit = TomMemorySamlAuditSink();
    participants = TomMemorySamlParticipants();
    protocolState = TomMemoryProtocolStateStore();
    sessionStore = TomMemorySessionStore();
    sessions = TomSessions(store: sessionStore);
    sessionId = await TomTenantContext.run('acme', () async {
      final opened = await sessions.open(username: 'alice');
      return opened.session.id;
    });
    router = routerOf(build());
  });

  Future<_Sent> redirect(
    Router on,
    String xml,
    TomSamlMessageKind kind, {
    pc.PrivateKey? key,
    String? relayState,
  }) async {
    final query = TomSamlRedirectBinding.encode(
      xml,
      kind: kind,
      relayState: relayState,
      signingKey: key,
    );
    final response = await on.call(Request('GET', Uri.parse('$_slo?$query')));
    return _Sent(response, await response.readAsString());
  }

  Future<_Sent> post(
    Router on,
    String xml,
    TomSamlMessageKind kind, {
    pc.PrivateKey? key,
    String? relayState,
  }) async {
    var message = xml;
    if (key != null) {
      final document = XmlDocument.parse(xml);
      TomXmlSignatureVerifier.signEnveloped(document.rootElement, key);
      message = document.toXmlString();
    }
    final response = await on.call(
      Request(
        'POST',
        Uri.parse(_slo),
        body:
            '${kind.parameter}='
            '${Uri.encodeQueryComponent(base64.encode(utf8.encode(message)))}'
            '${relayState == null ? '' : '&RelayState=${Uri.encodeQueryComponent(relayState)}'}',
        headers: {'content-type': 'application/x-www-form-urlencoded'},
      ),
    );
    return _Sent(response, await response.readAsString());
  }

  Future<bool> sessionEnded() async =>
      (await sessionStore.read('acme', sessionId))!.isEnded;

  void expectRefused(_Sent sent, String key) {
    expect(sent.response.statusCode, 400, reason: sent.body);
    expect(sent.body, contains(key));
    expect(audit.events.last.name, 'saml.logoutRefused');
    expect(audit.events.last.reason, key);
  }

  group('SP-initiated', () {
    test('SLO-1: a Redirect LogoutRequest from one provider reaches the other '
        'by the POST binding, skips the one without an endpoint, ends the '
        'session and answers Success by the Redirect binding', () async {
      final wiki = await signOn('wiki');
      final crm = await signOn('crm');
      await signOn('files');

      final toCrm = await redirect(
        router,
        _logoutRequest('wiki', wiki.nameId, sessionIndex: wiki.sessionIndex),
        TomSamlMessageKind.request,
        key: _spKey,
        relayState: 'wiki-state',
      );
      expect(toCrm.isRedirect, isFalse);
      expect(toCrm.destination, 'https://crm.example.test/slo');
      final request = toCrm.message(TomSamlMessageKind.request).rootElement;
      expect(request.name.local, 'LogoutRequest');
      expect(
        request.getAttribute('Destination'),
        'https://crm.example.test/slo',
      );
      expect(
        request
            .findElements('NameID', namespaceUri: TomSamlNames.assertion)
            .single
            .innerText,
        crm.nameId,
      );
      expect(
        request
            .findElements('SessionIndex', namespaceUri: TomSamlNames.protocol)
            .single
            .innerText,
        crm.sessionIndex,
      );
      expect(
        await sessionEnded(),
        isFalse,
        reason: 'not before the chain ends',
      );

      final toWiki = await post(
        router,
        _logoutResponse('crm', request.getAttribute('ID')!),
        TomSamlMessageKind.response,
        key: _spEcKey,
      );
      expect(toWiki.isRedirect, isTrue);
      expect(toWiki.destination, 'https://wiki.example.test/slo');
      expect(toWiki.relayState, 'wiki-state');
      final answer = toWiki.message(TomSamlMessageKind.response);
      expect(answer.rootElement.name.local, 'LogoutResponse');
      expect(answer.rootElement.getAttribute('InResponseTo'), '_lr1');
      expect(_statusOf(answer), TomSamlStatus.success);
      expect(_statusOf(answer, second: true), isNull);
      expect(await sessionEnded(), isTrue);
      expect(await participants.ofSession(_issuer, sessionId), isEmpty);
      expect(audit.events.last.name, 'saml.logout');
      expect(audit.events.last.detail, 'sp-initiated');
    });

    test(
      'SLO-2: a POST LogoutRequest; the other provider reached by '
      'Redirect, its failure answered PartialLogout by the POST binding',
      () async {
        final wiki = await signOn('wiki');
        final crm = await signOn('crm');
        final toWiki = await post(
          router,
          _logoutRequest('crm', crm.nameId),
          TomSamlMessageKind.request,
          key: _spKey,
          relayState: 'crm-state',
        );
        expect(toWiki.isRedirect, isTrue);
        expect(toWiki.destination, 'https://wiki.example.test/slo');
        final request = toWiki.message(TomSamlMessageKind.request).rootElement;
        expect(
          request
              .findElements('NameID', namespaceUri: TomSamlNames.assertion)
              .single
              .innerText,
          wiki.nameId,
        );
        final toCrm = await redirect(
          router,
          _logoutResponse(
            'wiki',
            request.getAttribute('ID')!,
            status: 'urn:oasis:names:tc:SAML:2.0:status:Responder',
          ),
          TomSamlMessageKind.response,
          key: _spKey,
        );
        expect(toCrm.isRedirect, isFalse);
        expect(toCrm.destination, 'https://crm.example.test/slo');
        expect(toCrm.relayState, 'crm-state');
        final answer = toCrm.message(TomSamlMessageKind.response);
        expect(_statusOf(answer), TomSamlStatus.success);
        expect(_statusOf(answer, second: true), tomSamlPartialLogout);
        expect(await sessionEnded(), isTrue);
      },
    );

    test(
      'SLO-3: the only other provider has no endpoint: answered at once',
      () async {
        final wiki = await signOn('wiki');
        await signOn('files');
        final answer = await redirect(
          router,
          _logoutRequest('wiki', wiki.nameId),
          TomSamlMessageKind.request,
          key: _spKey,
        );
        expect(answer.destination, 'https://wiki.example.test/slo');
        expect(
          _statusOf(answer.message(TomSamlMessageKind.response)),
          TomSamlStatus.success,
        );
        expect(await sessionEnded(), isTrue);
      },
    );

    test('SLO-4: a second instance sharing the protocol state carries the '
        'chain on', () async {
      final wiki = await signOn('wiki');
      await signOn('crm');
      final toCrm = await redirect(
        router,
        _logoutRequest('wiki', wiki.nameId),
        TomSamlMessageKind.request,
        key: _spKey,
      );
      final id = toCrm
          .message(TomSamlMessageKind.request)
          .rootElement
          .getAttribute('ID')!;
      // Another node: another feature instance over the same stores.
      final other = routerOf(build());
      final toWiki = await post(
        other,
        _logoutResponse('crm', id),
        TomSamlMessageKind.response,
        key: _spKey,
      );
      expect(toWiki.destination, 'https://wiki.example.test/slo');
      expect(await sessionEnded(), isTrue);
    });
  });

  group('IdP-initiated', () {
    test('SLO-5: the application\'s sign-out reaches both providers and '
        'returns', () async {
      await signOn('wiki');
      await signOn('crm');
      await signOn('files');
      var sent = _Sent(
        await router.call(
          Request('GET', Uri.parse('$_base/logout?return=/home')),
        ),
        '',
      );
      sent = _Sent(sent.response, await sent.response.readAsString());
      final reached = <String>[];
      for (
        var step = 0;
        step < 3 && sent.destination.endsWith('/slo');
        step++
      ) {
        final request = sent.message(TomSamlMessageKind.request).rootElement;
        final provider = Uri.parse(sent.destination).host.split('.').first;
        reached.add(provider);
        sent = await post(
          router,
          _logoutResponse(provider, request.getAttribute('ID')!),
          TomSamlMessageKind.response,
          key: _spKey,
        );
      }
      expect(reached.toSet(), {'wiki', 'crm'});
      expect(sent.isRedirect, isTrue);
      expect(sent.response.headers['location'], 'https://id.example.test/home');
      expect(await sessionEnded(), isTrue);
      expect(audit.events.last.detail, 'idp-initiated');
    });

    test('SLO-6: the public method, and a session signed on nowhere', () async {
      final idp = build();
      final direct = await idp.logout(
        _issuer,
        sessionId,
        returnUrl: 'https://app.example.test/bye',
      );
      expect(direct.statusCode, 302);
      expect(direct.headers['location'], 'https://app.example.test/bye');
      expect(await sessionEnded(), isTrue);
    });

    test(
      'SLO-7: a return URL outside the issuer\'s origin is refused',
      () async {
        final response = await router.call(
          Request(
            'GET',
            Uri.parse('$_base/logout?return=https://evil.example.test/'),
          ),
        );
        expectRefused(
          _Sent(response, await response.readAsString()),
          'saml.slo.bad_return',
        );
        final protocolRelative = await router.call(
          Request(
            'GET',
            Uri.parse('$_base/logout?return=//evil.example.test/'),
          ),
        );
        expect(protocolRelative.statusCode, 400);
      },
    );
  });

  group('refused', () {
    test(
      'SLO-R1: unsigned where required; a signature that does not verify',
      () async {
        registry.register(
          _provider(
            'wiki',
            sloBinding: TomSamlNames.redirectBinding,
            requireSignedRequests: true,
          ),
          tenant: 'acme',
        );
        final wiki = await signOn('wiki');
        expectRefused(
          await redirect(
            router,
            _logoutRequest('wiki', wiki.nameId),
            TomSamlMessageKind.request,
          ),
          'saml.signature.missing',
        );
        expectRefused(
          await post(
            router,
            _logoutRequest('wiki', wiki.nameId, id: '_lr2'),
            TomSamlMessageKind.request,
            key: _otherKey,
          ),
          'saml.signature.invalid',
        );
        expect(await sessionEnded(), isFalse);
      },
    );

    test('SLO-R2: an unknown provider, no issuer, a provider without an '
        'endpoint', () async {
      expectRefused(
        await redirect(
          router,
          _logoutRequest('nobody', 'x'),
          TomSamlMessageKind.request,
        ),
        'saml.slo.unknown_provider',
      );
      expectRefused(
        await redirect(
          router,
          _logoutRequest('wiki', 'x', withIssuer: false),
          TomSamlMessageKind.request,
        ),
        'saml.slo.missing_issuer',
      );
      expectRefused(
        await redirect(
          router,
          _logoutRequest('files', 'x'),
          TomSamlMessageKind.request,
          key: _spKey,
        ),
        'saml.slo.no_endpoint',
      );
    });

    test('SLO-R3: an unknown session: refused unsigned, answered Success '
        'signed', () async {
      expectRefused(
        await redirect(
          router,
          _logoutRequest('wiki', 'nobody-known'),
          TomSamlMessageKind.request,
        ),
        'saml.slo.unknown_session',
      );
      final answer = await redirect(
        router,
        _logoutRequest('wiki', 'nobody-known', id: '_lr2'),
        TomSamlMessageKind.request,
        key: _spKey,
      );
      expect(answer.destination, 'https://wiki.example.test/slo');
      expect(
        _statusOf(answer.message(TomSamlMessageKind.response)),
        TomSamlStatus.success,
      );
    });

    test(
      'SLO-R4: a replayed LogoutRequest and a replayed LogoutResponse',
      () async {
        final wiki = await signOn('wiki');
        await signOn('crm');
        final toCrm = await redirect(
          router,
          _logoutRequest('wiki', wiki.nameId),
          TomSamlMessageKind.request,
          key: _spKey,
        );
        expectRefused(
          await redirect(
            router,
            _logoutRequest('wiki', wiki.nameId),
            TomSamlMessageKind.request,
            key: _spKey,
          ),
          'saml.slo.replayed',
        );
        final id = toCrm
            .message(TomSamlMessageKind.request)
            .rootElement
            .getAttribute('ID')!;
        await post(
          router,
          _logoutResponse('crm', id),
          TomSamlMessageKind.response,
          key: _spKey,
        );
        expectRefused(
          await post(
            router,
            _logoutResponse('crm', id),
            TomSamlMessageKind.response,
            key: _spKey,
          ),
          'saml.slo.replayed',
        );
      },
    );

    test('SLO-R5: a LogoutResponse from another provider than the chain '
        'awaits', () async {
      final wiki = await signOn('wiki');
      await signOn('crm');
      final toCrm = await redirect(
        router,
        _logoutRequest('wiki', wiki.nameId),
        TomSamlMessageKind.request,
        key: _spKey,
      );
      final id = toCrm
          .message(TomSamlMessageKind.request)
          .rootElement
          .getAttribute('ID')!;
      expectRefused(
        await post(
          router,
          _logoutResponse('wiki', id),
          TomSamlMessageKind.response,
          key: _spKey,
        ),
        'saml.slo.unexpected_response',
      );
    });

    test('SLO-R6: stale, addressed elsewhere, or without an ID', () async {
      expectRefused(
        await redirect(
          router,
          _logoutRequest('wiki', 'x', age: const Duration(minutes: 10)),
          TomSamlMessageKind.request,
        ),
        'saml.slo.stale',
      );
      expectRefused(
        await redirect(
          router,
          _logoutRequest('wiki', 'x', destination: '$_base/elsewhere'),
          TomSamlMessageKind.request,
        ),
        'saml.slo.wrong_destination',
      );
      expectRefused(
        await redirect(
          router,
          _logoutRequest('wiki', 'x').replaceFirst('ID="_lr1" ', ''),
          TomSamlMessageKind.request,
        ),
        'saml.slo.missing_id',
      );
    });

    test('SLO-R7: without a signing key', () async {
      final wiki = await signOn('wiki');
      final bare = TomSamlIdentityProvider(
        issuers: const _Issuers(),
        serviceProviders: registry,
        keys: TomStaticSamlIdentityProviderKeys({'acme': []}),
        audit: audit,
        participants: participants,
        protocolState: protocolState,
        sessions: sessions,
      );
      expectRefused(
        await redirect(
          routerOf(bare),
          _logoutRequest('wiki', wiki.nameId),
          TomSamlMessageKind.request,
          key: _spKey,
        ),
        'saml.slo.no_signing_key',
      );
    });

    test('SLO-R8: a message that cannot be read', () async {
      expectRefused(
        await post(
          router,
          '<!DOCTYPE x>${_logoutRequest('wiki', 'x')}',
          TomSamlMessageKind.request,
        ),
        'saml.request.doctype',
      );
    });
  });
}
