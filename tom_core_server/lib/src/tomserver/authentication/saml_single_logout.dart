/// The single logout service of the SAML identity provider
/// (`TomSamlIdentityProvider`): the Single Logout profile (SAML Profiles 2.0,
/// section 4.4), front-channel, in both directions (BQ-510 (a)).
///
/// **SP-initiated.** A provider's `LogoutRequest` arrives at
/// `<issuer>/saml/slo` by the HTTP-Redirect or the HTTP-POST binding. Every
/// other provider signed on in the same session that registered a single
/// logout service then gets a `LogoutRequest` in turn, through the browser,
/// signed with the tenant's active key; its `LogoutResponse` comes back at
/// `<issuer>/saml/slo`. Then the session ends (`TomSessions.end`,
/// `signOut`) and the first provider gets its `LogoutResponse`: `Success`,
/// with the second-level `PartialLogout` when a provider did not answer
/// `Success`.
///
/// **IdP-initiated.** `TomSamlIdentityProvider.logout` — and
/// `GET <issuer>/saml/logout` for the application's sign-out page — runs the
/// same chain for a session that signs out, then sends the browser to the
/// return URL.
///
/// The chain's progress is kept in the feature's protocol state
/// (`TomProtocolStateKind.samlLogoutChain`) under the id of the
/// `LogoutRequest` it awaits the answer to, taken once: another node sharing
/// the store carries the chain on.
///
/// | Refused as | Because |
/// | --- | --- |
/// | `saml.request.*`, `saml.response.*`, `saml.redirect.malformed` | The message cannot be read (`TomSamlXml.parse`). |
/// | `saml.slo.missing_issuer`, `saml.slo.unknown_provider` | No `Issuer`, or no registered provider. |
/// | `saml.signature.*` | Unsigned where required, or a signature that does not verify. |
/// | `saml.slo.wrong_destination`, `saml.slo.stale`, `saml.slo.missing_id` | Addressed elsewhere (required on a signed message), issued outside the request lifetime and clock skew or past its `NotOnOrAfter`, no `ID`. |
/// | `saml.slo.replayed` | A `LogoutRequest` id seen before, or a `LogoutResponse` to a request no chain awaits (answered already, or never sent). |
/// | `saml.slo.unexpected_response` | A `LogoutResponse` from another provider than the chain awaits. |
/// | `saml.slo.unknown_session` | An unsigned `LogoutRequest` naming no recorded sign-on. A signed one is answered `Success`: the session is already gone. |
/// | `saml.slo.no_endpoint` | The provider registered no single logout service to answer at. |
/// | `saml.slo.bad_return` | The return URL of `GET <issuer>/saml/logout` is not under the issuer's origin. |
/// | `saml.slo.no_signing_key` | The tenant holds no active signing key. |
///
/// Each is answered with the error page and audited `saml.logoutRefused`
/// with its key.
library;

import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:xml/xml.dart';

import '../audit/audit_record.dart';
import 'authorization_server_hooks.dart';
import 'protocol_state.dart';
import 'saml_identity_provider.dart';
import 'saml_identity_provider_hooks.dart';
import 'saml_provider.dart';
import 'saml_single_sign_on.dart';
import 'saml_xml_signature.dart';
import 'sessions.dart';

/// SAML 2.0's `PartialLogout` second-level status code.
const String tomSamlPartialLogout =
    'urn:oasis:names:tc:SAML:2.0:status:PartialLogout';

/// The `LogoutRequest` and `LogoutResponse` documents of single logout,
/// before their signatures.
abstract final class TomSamlLogoutMessages {
  /// A `LogoutRequest` of [issuer] to [destination] about [participant]'s
  /// sign-on to the provider [serviceProvider] (its entity id), under [id].
  static XmlDocument request({
    required String id,
    required String issuer,
    required String destination,
    required String serviceProvider,
    required TomSamlParticipant participant,
    required DateTime now,
    required Duration lifetime,
  }) {
    final qualified =
        participant.nameIdFormat == TomSamlNameIdFormat.persistent ||
        participant.nameIdFormat == TomSamlNameIdFormat.transient;
    return XmlDocument.parse(
      '<samlp:LogoutRequest xmlns:samlp="${TomSamlNames.protocol}" '
      'xmlns:saml="${TomSamlNames.assertion}" ID="${_attr(id)}" '
      'Version="2.0" IssueInstant="${_instant(now)}" '
      'Destination="${_attr(destination)}" '
      'NotOnOrAfter="${_instant(now.add(lifetime))}">'
      '<saml:Issuer>${_text(issuer)}</saml:Issuer>'
      '<saml:NameID Format="${participant.nameIdFormat.uri}"'
      '${qualified ? ' NameQualifier="${_attr(issuer)}" SPNameQualifier="${_attr(serviceProvider)}"' : ''}>'
      '${_text(participant.nameId)}</saml:NameID>'
      '<samlp:SessionIndex>${_text(participant.sessionIndex)}'
      '</samlp:SessionIndex>'
      '</samlp:LogoutRequest>',
    );
  }

  /// A `LogoutResponse` of [issuer] to [destination] answering
  /// [inResponseTo]: `Success`, with `PartialLogout` under it when [partial].
  static XmlDocument response({
    required String issuer,
    required String destination,
    required String inResponseTo,
    required bool partial,
    required DateTime now,
  }) => XmlDocument.parse(
    '<samlp:LogoutResponse xmlns:samlp="${TomSamlNames.protocol}" '
    'xmlns:saml="${TomSamlNames.assertion}" '
    'ID="${TomSamlNameIds.randomId()}" Version="2.0" '
    'IssueInstant="${_instant(now)}" Destination="${_attr(destination)}" '
    'InResponseTo="${_attr(inResponseTo)}">'
    '<saml:Issuer>${_text(issuer)}</saml:Issuer>'
    '<samlp:Status><samlp:StatusCode Value="${TomSamlStatus.success}">'
    '${partial ? '<samlp:StatusCode Value="$tomSamlPartialLogout"/>' : ''}'
    '</samlp:StatusCode></samlp:Status>'
    '</samlp:LogoutResponse>',
  );

  static String _instant(DateTime instant) =>
      '${instant.toUtc().toIso8601String().substring(0, 19)}Z';

  static String _text(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  static String _attr(String value) => _text(value).replaceAll('"', '&quot;');
}

/// A message read at the single logout service.
class _Inbound {
  const _Inbound(this.document, this.relayState, this.rawQuery);

  final XmlDocument document;
  final String? relayState;

  /// The raw query of the HTTP-Redirect binding; `null` for the POST one.
  final String? rawQuery;

  bool get isRedirect => rawQuery != null;
}

/// The single logout service of [identityProvider]; see the library
/// documentation.
class TomSamlSingleLogout {
  /// The service of [identityProvider].
  const TomSamlSingleLogout(this.identityProvider);

  /// The identity provider it serves.
  final TomSamlIdentityProvider identityProvider;

  /// `GET` (HTTP-Redirect) or `POST` (HTTP-POST) `/t/<segment>/saml/slo`: a
  /// provider's `LogoutRequest`, or its `LogoutResponse` to the chain.
  Future<Response> handle(Request request, String segment) =>
      identityProvider.atIssuer(
        segment,
        TomSamlOperations.singleLogout,
        (issuer) => _guarded(issuer, () async {
          final (kind, inbound) = await _read(request);
          return kind == TomSamlMessageKind.request
              ? _logoutRequest(issuer, inbound)
              : _logoutResponse(issuer, inbound);
        }),
      );

  /// `GET /t/<segment>/saml/logout?return=<url>`: the application's sign-out
  /// page ends the browser's session ([TomSamlUserAuthentication
  /// .currentSession]) with single logout, then sends the browser to `return`
  /// — a URL under the issuer's origin, the issuer itself by default.
  Future<Response> signOut(Request request, String segment) =>
      identityProvider.atIssuer(
        segment,
        TomSamlOperations.singleLogout,
        (issuer) => _guarded(issuer, () async {
          final returnUrl = _returnUrlOf(issuer, request);
          final session = await identityProvider.userAuthentication
              ?.currentSession(issuer, request);
          if (session == null) return Response.found(returnUrl);
          return logout(issuer, session, returnUrl: returnUrl);
        }),
      );

  /// Single logout of [sessionId] at [issuer], started by the identity
  /// provider: a `LogoutRequest` to each provider signed on in the session,
  /// then the session ends and the browser goes to [returnUrl]. Runs in the
  /// issuer's tenant.
  Future<Response> logout(
    TomOidcIssuer issuer,
    String sessionId, {
    required String returnUrl,
  }) async {
    final participants = await identityProvider.participants.ofSession(
      issuer,
      sessionId,
    );
    return _continue(issuer, {
      'sessions': [sessionId],
      'remaining': [
        for (final participant in participants) _participantJson(participant),
      ],
      'partial': false,
      'origin': {'kind': 'idp', 'returnUrl': returnUrl},
    });
  }

  Future<Response> _guarded(
    TomOidcIssuer issuer,
    Future<Response> Function() body,
  ) async {
    try {
      return await body();
    } on TomSamlException catch (error) {
      await identityProvider.audit.record(
        TomSamlEvent(
          name: 'saml.logoutRefused',
          issuer: issuer.issuer,
          outcome: TomAuditOutcome.denied,
          reason: error.key,
        ),
      );
      tomLog.warn('SAML single logout refused (${error.key}): $error');
      return identityProvider.errorPages.refused(
        TomSamlSignOnRefusal(
          key: error.key,
          message: error.clientMessage('The logout was refused.'),
          issuer: issuer,
        ),
      );
    }
  }

  // -------------------------------------------------------------------------
  // Reading
  // -------------------------------------------------------------------------

  Future<(TomSamlMessageKind, _Inbound)> _read(Request request) async {
    if (request.method == 'GET') {
      final raw = request.requestedUri.query;
      final parameters = TomSamlRedirectBinding.rawParameters(raw);
      final kind = parameters.containsKey('SAMLRequest')
          ? TomSamlMessageKind.request
          : TomSamlMessageKind.response;
      final document = TomSamlRedirectBinding.read(
        raw,
        kind: kind,
        roots: {_rootOf(kind)},
      );
      return (
        kind,
        _Inbound(
          document,
          TomSamlRedirectBinding.parameter(raw, 'RelayState'),
          raw,
        ),
      );
    }
    final form = await TomSamlSingleSignOn.readForm(request);
    final kind = form.containsKey('SAMLRequest')
        ? TomSamlMessageKind.request
        : TomSamlMessageKind.response;
    final message = form[kind.parameter];
    if (message == null) {
      throw TomSamlException(
        'saml.request.malformed',
        'The form carries no SAMLRequest or SAMLResponse.',
      );
    }
    final document = TomSamlXml.parse(
      message,
      kind: kind,
      roots: {_rootOf(kind)},
    );
    return (kind, _Inbound(document, form['RelayState'], null));
  }

  static String _rootOf(TomSamlMessageKind kind) =>
      kind == TomSamlMessageKind.request ? 'LogoutRequest' : 'LogoutResponse';

  /// The provider that sent [inbound], its signature checked where required
  /// or present, its `Destination` and freshness checked; answers it and
  /// whether the message was signed.
  Future<(TomSamlServiceProvider, bool)> _trusted(
    TomOidcIssuer issuer,
    _Inbound inbound,
  ) async {
    final root = inbound.document.rootElement;
    final entityId =
        _child(root, TomSamlNames.assertion, 'Issuer')?.innerText.trim() ?? '';
    if (entityId.isEmpty) {
      throw TomSamlException(
        'saml.slo.missing_issuer',
        'The message names no Issuer.',
      );
    }
    final provider = await identityProvider.serviceProviders.byEntityId(
      issuer,
      entityId,
    );
    if (provider == null) {
      throw TomSamlException(
        'saml.slo.unknown_provider',
        'No service provider is registered with the entity id "$entityId".',
      );
    }
    final signed = inbound.isRedirect
        ? TomSamlRedirectBinding.isSigned(inbound.rawQuery!)
        : TomXmlSignatureVerifier.signatureOf(root) != null;
    final required =
        provider.requireSignedRequests ||
        await identityProvider.settings.requireSignedRequests(issuer);
    if (required || signed) {
      if (inbound.isRedirect) {
        TomSamlRedirectBinding.verifySignature(
          inbound.rawQuery!,
          provider.signingKeys,
        );
      } else {
        TomXmlSignatureVerifier(
          provider.signingKeys,
        ).verifyMessage(inbound.document);
      }
    }
    final endpoint = issuer.endpoint(TomSamlIdentityProvider.paths['slo']!);
    final destination = root.getAttribute('Destination');
    if (destination != endpoint && (destination != null || signed)) {
      throw TomSamlException(
        'saml.slo.wrong_destination',
        'The message is addressed to "$destination", not to $endpoint.',
      );
    }
    final now = tomNow();
    final skew = identityProvider.clockSkew;
    final instant = DateTime.tryParse(root.getAttribute('IssueInstant') ?? '');
    final notOnOrAfter = DateTime.tryParse(
      root.getAttribute('NotOnOrAfter') ?? '',
    );
    if (instant == null ||
        instant.isAfter(now.add(skew)) ||
        instant.isBefore(
          now.subtract(identityProvider.requestLifetime).subtract(skew),
        ) ||
        (notOnOrAfter != null && !now.isBefore(notOnOrAfter.add(skew)))) {
      throw TomSamlException(
        'saml.slo.stale',
        'The message was issued at ${root.getAttribute('IssueInstant')}, '
            'outside the request lifetime and the clock skew.',
      );
    }
    if ((root.getAttribute('ID') ?? '').isEmpty) {
      throw TomSamlException(
        'saml.slo.missing_id',
        'The message carries no ID.',
      );
    }
    return (provider, signed);
  }

  // -------------------------------------------------------------------------
  // A provider's LogoutRequest
  // -------------------------------------------------------------------------

  Future<Response> _logoutRequest(
    TomOidcIssuer issuer,
    _Inbound inbound,
  ) async {
    final (provider, signed) = await _trusted(issuer, inbound);
    final root = inbound.document.rootElement;
    if (provider.singleLogoutService == null) {
      throw TomSamlException(
        'saml.slo.no_endpoint',
        'The service provider ${provider.entityId} registered no single '
            'logout service to answer at.',
      );
    }
    final id = root.getAttribute('ID')!;
    if (!await identityProvider.protocolState.acceptOnce(
      TomProtocolStateKind.samlLogoutRequest,
      '${provider.entityId} $id',
      lifetime: identityProvider.requestLifetime,
    )) {
      throw TomSamlException(
        'saml.slo.replayed',
        'The logout request $id of ${provider.entityId} was received before.',
      );
    }
    final nameId =
        _child(root, TomSamlNames.assertion, 'NameID')?.innerText.trim() ?? '';
    final indexes = {
      for (final element in root.childElements)
        if (element.name.local == 'SessionIndex' &&
            element.name.namespaceUri == TomSamlNames.protocol)
          element.innerText.trim(),
    };
    final matched = [
      for (final signOn in await identityProvider.participants.byNameId(
        issuer,
        provider.id,
        nameId,
      ))
        if (indexes.isEmpty || indexes.contains(signOn.sessionIndex)) signOn,
    ];
    if (matched.isEmpty && !signed) {
      throw TomSamlException(
        'saml.slo.unknown_session',
        'The unsigned logout request names no sign-on of ${provider.entityId}.',
      );
    }
    final sessions = {for (final signOn in matched) signOn.sessionId};
    final remaining = <Map<String, Object?>>[];
    for (final session in sessions) {
      await identityProvider.participants.remove(
        issuer,
        session,
        serviceProvider: provider.id,
      );
      for (final other in await identityProvider.participants.ofSession(
        issuer,
        session,
      )) {
        remaining.add(_participantJson(other));
      }
    }
    return _continue(issuer, {
      'sessions': sessions.toList(),
      'remaining': remaining,
      'partial': false,
      'origin': {
        'kind': 'sp',
        'provider': provider.id,
        'requestId': id,
        'relayState': inbound.relayState,
      },
    });
  }

  // -------------------------------------------------------------------------
  // A provider's LogoutResponse
  // -------------------------------------------------------------------------

  Future<Response> _logoutResponse(
    TomOidcIssuer issuer,
    _Inbound inbound,
  ) async {
    final (provider, _) = await _trusted(issuer, inbound);
    final root = inbound.document.rootElement;
    final inResponseTo = root.getAttribute('InResponseTo') ?? '';
    final chain = inResponseTo.isEmpty
        ? null
        : await identityProvider.protocolState.take(
            TomProtocolStateKind.samlLogoutChain,
            inResponseTo,
          );
    if (chain == null) {
      throw TomSamlException(
        'saml.slo.replayed',
        'No single logout awaits an answer to "$inResponseTo".',
      );
    }
    if (chain['awaiting'] != provider.id) {
      throw TomSamlException(
        'saml.slo.unexpected_response',
        'The single logout awaits another provider than '
            '${provider.entityId}.',
      );
    }
    final status = _child(root, TomSamlNames.protocol, 'Status');
    final code = status == null
        ? null
        : _child(status, TomSamlNames.protocol, 'StatusCode');
    final succeeded = code?.getAttribute('Value') == TomSamlStatus.success;
    return _continue(
      issuer,
      {...chain, 'partial': chain['partial'] == true || !succeeded}
        ..remove('awaiting'),
    );
  }

  // -------------------------------------------------------------------------
  // The chain
  // -------------------------------------------------------------------------

  /// Sends the next provider of [chain] its `LogoutRequest`, or — with none
  /// left that registered a single logout service — ends the sessions and
  /// answers the chain's origin.
  Future<Response> _continue(
    TomOidcIssuer issuer,
    Map<String, Object?> chain,
  ) async {
    final remaining = [
      for (final entry in chain['remaining']! as List)
        (entry as Map).cast<String, Object?>(),
    ];
    while (remaining.isNotEmpty) {
      final next = _participantOf(remaining.removeAt(0));
      await identityProvider.participants.remove(
        issuer,
        next.sessionId,
        serviceProvider: next.serviceProvider,
      );
      final provider = await identityProvider.serviceProviders.byId(
        issuer,
        next.serviceProvider,
      );
      final endpoint = provider?.singleLogoutService;
      if (provider == null || endpoint == null) continue;
      final id = TomSamlNameIds.randomId();
      final stored = await identityProvider.protocolState.put(
        TomProtocolStateKind.samlLogoutChain,
        id,
        {...chain, 'remaining': remaining, 'awaiting': provider.id},
        lifetime: identityProvider.logoutLifetime,
      );
      if (!stored) continue;
      final message = TomSamlLogoutMessages.request(
        id: id,
        issuer: issuer.issuer,
        destination: endpoint.location,
        serviceProvider: provider.entityId,
        participant: next,
        now: tomNow(),
        lifetime: identityProvider.logoutLifetime,
      );
      await identityProvider.audit.record(
        TomSamlEvent(
          name: 'saml.logoutRequestSent',
          issuer: issuer.issuer,
          serviceProvider: provider.entityId,
          subject: next.subject,
        ),
      );
      return _send(issuer, endpoint, message, kind: TomSamlMessageKind.request);
    }
    return _finish(issuer, chain);
  }

  Future<Response> _finish(
    TomOidcIssuer issuer,
    Map<String, Object?> chain,
  ) async {
    final sessions = identityProvider.sessions;
    for (final session in [
      for (final id in chain['sessions']! as List) '$id',
    ]) {
      await identityProvider.participants.remove(issuer, session);
      await sessions?.end(session, TomSessionEndCause.signOut);
    }
    final partial = chain['partial'] == true;
    final origin = (chain['origin']! as Map).cast<String, Object?>();
    await identityProvider.audit.record(
      TomSamlEvent(
        name: 'saml.logout',
        issuer: issuer.issuer,
        serviceProvider: origin['kind'] == 'sp'
            ? '${origin['provider']}'
            : null,
        outcome: partial ? TomAuditOutcome.failed : TomAuditOutcome.succeeded,
        detail: [
          '${origin['kind']}-initiated',
          if (partial) 'partial',
        ].join(', '),
      ),
    );
    if (origin['kind'] == 'idp') {
      return Response.found('${origin['returnUrl']}');
    }
    final provider = await identityProvider.serviceProviders.byId(
      issuer,
      '${origin['provider']}',
    );
    final endpoint = provider?.singleLogoutService;
    if (endpoint == null) {
      throw TomSamlException(
        'saml.slo.no_endpoint',
        'The service provider ${origin['provider']} no longer has a single '
            'logout service to answer at.',
      );
    }
    final response = TomSamlLogoutMessages.response(
      issuer: issuer.issuer,
      destination: endpoint.location,
      inResponseTo: '${origin['requestId']}',
      partial: partial,
      now: tomNow(),
    );
    return _send(
      issuer,
      endpoint,
      response,
      kind: TomSamlMessageKind.response,
      relayState: origin['relayState'] as String?,
    );
  }

  /// [message] to [endpoint] through the browser, signed with the tenant's
  /// active key: a redirect with the signed query (HTTP-Redirect), or the
  /// auto-submitting form of the enveloped-signed message (HTTP-POST).
  Future<Response> _send(
    TomOidcIssuer issuer,
    TomSamlEndpoint endpoint,
    XmlDocument message, {
    required TomSamlMessageKind kind,
    String? relayState,
  }) async {
    final signer = (await identityProvider.keys.published(
      issuer,
    )).where((key) => key.isActive).firstOrNull;
    if (signer == null) {
      throw TomSamlException(
        'saml.slo.no_signing_key',
        'The identity provider of ${issuer.issuer} has no active signing key.',
      );
    }
    if (endpoint.binding == TomSamlNames.redirectBinding) {
      final query = TomSamlRedirectBinding.encode(
        message.toXmlString(),
        kind: kind,
        relayState: relayState,
        signingKey: signer.privateKey,
      );
      final separator = endpoint.location.contains('?') ? '&' : '?';
      return Response.found(
        '${endpoint.location}$separator$query',
        headers: const {'cache-control': 'no-store'},
      );
    }
    TomXmlSignatureVerifier.signEnveloped(
      message.rootElement,
      signer.privateKey,
      certificate: signer.certificate,
    );
    return TomSamlSingleSignOn.postForm(
      endpoint.location,
      message.toXmlString(),
      relayState: relayState,
      parameter: kind.parameter,
    );
  }

  /// The `return` parameter of [request] — a path, or a URL under the
  /// issuer's origin — or the issuer itself.
  String _returnUrlOf(TomOidcIssuer issuer, Request request) {
    final given = request.requestedUri.queryParameters['return'];
    if (given == null || given.isEmpty) return issuer.issuer;
    final target = Uri.tryParse(given);
    final origin = Uri.parse(issuer.issuer).origin;
    final isPath =
        target != null &&
        !target.hasScheme &&
        !target.hasAuthority &&
        given.startsWith('/') &&
        !given.startsWith('//');
    if (isPath) return '$origin$given';
    if (target != null && target.hasScheme && target.origin == origin) {
      return given;
    }
    throw TomSamlException(
      'saml.slo.bad_return',
      'The return URL "$given" is not under $origin.',
    );
  }

  static Map<String, Object?> _participantJson(TomSamlParticipant signOn) => {
    'session': signOn.sessionId,
    'provider': signOn.serviceProvider,
    'nameId': signOn.nameId,
    'format': signOn.nameIdFormat.name,
    'sessionIndex': signOn.sessionIndex,
    'subject': signOn.subject,
  };

  static TomSamlParticipant _participantOf(Map<String, Object?> json) =>
      TomSamlParticipant(
        sessionId: '${json['session']}',
        serviceProvider: '${json['provider']}',
        nameId: '${json['nameId']}',
        nameIdFormat: TomSamlNameIdFormat.values.byName('${json['format']}'),
        sessionIndex: '${json['sessionIndex']}',
        subject: '${json['subject']}',
      );

  static XmlElement? _child(XmlElement parent, String namespace, String local) {
    for (final child in parent.childElements) {
      if (child.name.local == local && child.name.namespaceUri == namespace) {
        return child;
      }
    }
    return null;
  }
}
