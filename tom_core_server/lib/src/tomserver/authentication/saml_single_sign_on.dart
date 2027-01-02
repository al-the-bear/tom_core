/// The single sign-on service of the SAML identity provider
/// (`TomSamlIdentityProvider`): the Web Browser SSO profile (SAML Profiles
/// 2.0, section 4.1) as identity provider, SP-initiated over the HTTP-Redirect
/// and the HTTP-POST binding and IdP-initiated from the tenant's application
/// list, each answered by the HTTP-POST binding.
///
/// | Step | Refused as |
/// | --- | --- |
/// | The request read through `TomSamlXml.parse` | `saml.request.malformed`, `saml.request.doctype`, `saml.redirect.malformed` |
/// | An `Issuer` naming a registered provider | `saml.sso.missing_issuer`, `saml.sso.unknown_provider` |
/// | The provider and its application enabled | `saml.sso.provider_disabled`, `saml.sso.application_disabled` |
/// | The signature, where required or present | `saml.signature.*` |
/// | `Destination` this endpoint (required on a signed request) | `saml.sso.wrong_destination` |
/// | `IssueInstant` within the request lifetime and the clock skew | `saml.sso.stale` |
/// | An `ID`, answered once | `saml.sso.missing_id`, `saml.sso.replayed` |
/// | A registered assertion consumer service of the HTTP-POST binding | `saml.sso.unknown_acs`, `saml.sso.unsupported_binding` |
///
/// Each of these is answered with the error page ([TomSamlErrorPages]) and
/// nothing goes to the provider: the request cannot be trusted to name where
/// an answer may go. Once it can, a refusal is a SAML status in a `Response`
/// posted to the assertion consumer service (SAML Profiles 2.0, section
/// 4.1.3.5):
///
/// | Outcome | Status | Key |
/// | --- | --- | --- |
/// | The user cannot be signed in without interaction, and `IsPassive` | `Responder` / `NoPassive` | `saml.sso.no_passive` |
/// | The sign-in was refused | `Responder` / `AuthnFailed` | `saml.sso.authn_failed` |
/// | The user has no access to the provider's application | `Requester` / `RequestDenied` | `saml.sso.access_denied` |
/// | A `NameIDPolicy` format the provider is not registered for | `Requester` / `InvalidNameIDPolicy` | `saml.sso.name_id_policy` |
/// | The NameID the provider's format needs is not known for the user | `Responder` / `InvalidNameIDPolicy` | `saml.sso.name_id_unavailable` |
///
/// A configuration that cannot answer at all — no user authentication, no
/// signing key, no NameID secret, no encryption certificate where one is
/// wanted — is an error page: `saml.sso.not_configured`,
/// `saml.sso.no_signing_key`, `saml.sso.no_name_id_secret`,
/// `saml.sso.no_encryption_certificate`. The IdP-initiated start refuses a
/// provider whose IdP-initiated sign-on is off (`saml.sso.idp_initiated_off`).
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:xml/xml.dart';

import '../audit/audit_record.dart';
import 'authorization_server_hooks.dart';
import 'protocol_state.dart';
import 'saml_identity_provider.dart';
import 'saml_identity_provider_hooks.dart';
import 'saml_provider.dart';
import 'saml_xml_signature.dart';
import 'xml_encryption.dart';

/// SAML 2.0 status codes (SAML Core 2.0, section 3.2.2.2).
abstract final class TomSamlStatus {
  static const String _prefix = 'urn:oasis:names:tc:SAML:2.0:status:';

  /// The request succeeded.
  static const String success = '${_prefix}Success';

  /// The requester did something wrong.
  static const String requester = '${_prefix}Requester';

  /// The responder could not answer.
  static const String responder = '${_prefix}Responder';

  /// The user could not be authenticated.
  static const String authnFailed = '${_prefix}AuthnFailed';

  /// The responder will not answer this request.
  static const String requestDenied = '${_prefix}RequestDenied';

  /// The user cannot be authenticated without interaction.
  static const String noPassive = '${_prefix}NoPassive';

  /// The `NameIDPolicy` cannot be met.
  static const String invalidNameIdPolicy = '${_prefix}InvalidNameIDPolicy';
}

/// SAML 2.0 authentication context classes the identity provider names.
abstract final class TomSamlAuthnContext {
  /// A password over a protected transport.
  static const String passwordProtectedTransport =
      'urn:oasis:names:tc:SAML:2.0:ac:classes:PasswordProtectedTransport';

  /// Multi-factor authentication (the REFEDS MFA profile).
  static const String multiFactor = 'https://refeds.org/profile/mfa';

  /// Unspecified.
  static const String unspecified =
      'urn:oasis:names:tc:SAML:2.0:ac:classes:unspecified';

  /// The `amr` values (RFC 8176) that are a second factor.
  static const Set<String> secondFactors = {
    'otp',
    'sms',
    'tel',
    'hwk',
    'swk',
    'fpt',
    'face',
    'iris',
    'mfa',
    'pop',
  };

  /// The class [user]'s sign-in is: its `acr` when it has one, multi-factor
  /// when its `amr` holds a second factor, a protected password when it
  /// holds `pwd`, else unspecified.
  static String classOf(TomOidcAuthenticatedUser user) {
    final acr = user.acr;
    if (acr != null && acr.isNotEmpty) return acr;
    if (user.amr.any(secondFactors.contains)) return multiFactor;
    if (user.amr.contains('pwd')) return passwordProtectedTransport;
    return unspecified;
  }
}

/// The NameIDs the identity provider issues.
abstract final class TomSamlNameIds {
  static final Random _random = Random.secure();

  /// The persistent NameID of [subject] for the provider [entityId]: the
  /// HMAC-SHA256 of both under [secret], base64url without padding —
  /// stable for the provider, different for every other, and never the
  /// account id.
  static String persistent(List<int> secret, String subject, String entityId) =>
      base64Url
          .encode(
            crypto.Hmac(
              crypto.sha256,
              secret,
            ).convert(utf8.encode('$entityId\n$subject')).bytes,
          )
          .replaceAll('=', '');

  /// A fresh transient NameID.
  static String transient() => randomId();

  /// An `xs:ID` no one can guess: `_` and 32 hexadecimal digits.
  static String randomId() =>
      '_${List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
}

/// A sign-on the identity provider refused with its error page: [key], why,
/// at [issuer] for [serviceProvider] (its entity id) when known.
class TomSamlSignOnRefusal {
  /// A refusal.
  const TomSamlSignOnRefusal({
    required this.key,
    required this.message,
    this.issuer,
    this.serviceProvider,
  });

  /// The refusal's key (`saml.sso.*`, `saml.signature.*`, ...).
  final String key;

  /// What was wrong, for the operator's log and the page.
  final String message;

  /// The issuer asked, when known.
  final TomOidcIssuer? issuer;

  /// The provider's entity id, when known.
  final String? serviceProvider;
}

/// The pages a refused sign-on is answered with — never a message to the
/// provider.
abstract interface class TomSamlErrorPages {
  /// The page of [refusal].
  Future<Response> refused(TomSamlSignOnRefusal refusal);
}

/// The reference [TomSamlErrorPages]: a plain-text `400` naming the key,
/// never cached.
class TomPlainTextSamlErrorPages implements TomSamlErrorPages {
  /// The pages.
  const TomPlainTextSamlErrorPages();

  @override
  Future<Response> refused(TomSamlSignOnRefusal refusal) async => Response(
    400,
    body: 'The sign-on was refused (${refusal.key}).',
    headers: const {
      'content-type': 'text/plain; charset=utf-8',
      'cache-control': 'no-store',
    },
  );
}

/// A sign-on refused with a SAML status: a `Response` carrying [status]
/// and [secondStatus] is posted to the provider's assertion consumer service
/// instead of an assertion, and the refusal is recorded under its [key].
class TomSamlStatusRefusal extends TomSamlException {
  /// A refusal of [key] answered with [status] and [secondStatus].
  TomSamlStatusRefusal(
    String key,
    this.status,
    this.secondStatus,
    String message,
  ) : super(key, message);

  /// The top-level status code ([TomSamlStatus]).
  final String status;

  /// The second-level status code, or `null`.
  final String? secondStatus;
}

/// What an `AuthnRequest` asks, once it is trusted.
class _Asked {
  const _Asked({
    required this.provider,
    required this.acs,
    this.requestId,
    this.relayState,
    this.forceAuthn = false,
    this.isPassive = false,
    this.contexts = const [],
    this.nameIdFormat,
  });

  final TomSamlServiceProvider provider;
  final TomSamlEndpoint acs;
  final String? requestId;
  final String? relayState;
  final bool forceAuthn;
  final bool isPassive;
  final List<String> contexts;
  final String? nameIdFormat;
}

/// The single sign-on service of [identityProvider]; see the library
/// documentation.
class TomSamlSingleSignOn {
  /// The service of [identityProvider].
  const TomSamlSingleSignOn(this.identityProvider);

  /// The identity provider it serves.
  final TomSamlIdentityProvider identityProvider;

  /// `GET` (HTTP-Redirect) or `POST` (HTTP-POST) `/t/<segment>/saml/sso`.
  Future<Response> handle(Request request, String segment) =>
      identityProvider.atIssuer(
        segment,
        TomSamlOperations.singleSignOn,
        (issuer) => _guarded(issuer, null, () async {
          final asked = await _readRequest(issuer, request);
          return _signOn(issuer, request, asked);
        }),
      );

  /// `GET /t/<segment>/saml/start/<provider>`: an unsolicited response to
  /// the provider registered under [providerId] — only where its IdP-initiated
  /// sign-on is on (BQ-509 (a)).
  Future<Response> start(Request request, String segment, String providerId) =>
      identityProvider.atIssuer(
        segment,
        TomSamlOperations.singleSignOn,
        (issuer) => _guarded(issuer, null, () async {
          final provider = await identityProvider.serviceProviders.byId(
            issuer,
            providerId,
          );
          if (provider == null) {
            throw TomSamlException(
              'saml.sso.unknown_provider',
              'No service provider is registered under "$providerId".',
            );
          }
          await _requireEnabled(issuer, provider);
          if (!provider.idpInitiated) {
            throw TomSamlException(
              'saml.sso.idp_initiated_off',
              'The service provider ${provider.entityId} takes no '
                  'IdP-initiated sign-on.',
            );
          }
          final acs = provider.defaultAssertionConsumerService;
          if (acs == null) {
            throw TomSamlException(
              'saml.sso.unknown_acs',
              'The service provider ${provider.entityId} has no assertion '
                  'consumer service.',
            );
          }
          _requirePost(acs);
          return _signOn(
            issuer,
            request,
            _Asked(
              provider: provider,
              acs: acs,
              relayState: request.requestedUri.queryParameters['RelayState'],
            ),
          );
        }),
      );

  /// Runs [body], answering a page refusal with the error page.
  Future<Response> _guarded(
    TomOidcIssuer issuer,
    String? serviceProvider,
    Future<Response> Function() body,
  ) async {
    try {
      return await body();
    } on TomSamlException catch (error) {
      final refusal = TomSamlSignOnRefusal(
        key: error.key,
        message: error.clientMessage('The sign-on was refused.'),
        issuer: issuer,
        serviceProvider: serviceProvider,
      );
      await identityProvider.audit.record(
        TomSamlEvent(
          name: 'saml.signOnRefused',
          issuer: issuer.issuer,
          serviceProvider: serviceProvider,
          outcome: TomAuditOutcome.denied,
          reason: error.key,
        ),
      );
      tomLog.warn('SAML sign-on refused (${error.key}): $error');
      return identityProvider.errorPages.refused(refusal);
    }
  }

  // -------------------------------------------------------------------------
  // The request
  // -------------------------------------------------------------------------

  Future<_Asked> _readRequest(TomOidcIssuer issuer, Request request) async {
    final isRedirect = request.method == 'GET';
    final String? rawQuery;
    final XmlDocument document;
    final String? relayState;
    if (isRedirect) {
      rawQuery = request.requestedUri.query;
      document = TomSamlRedirectBinding.read(
        rawQuery,
        kind: TomSamlMessageKind.request,
        roots: const {'AuthnRequest'},
      );
      relayState = TomSamlRedirectBinding.parameter(rawQuery, 'RelayState');
    } else {
      rawQuery = null;
      final form = await readForm(request);
      final message = form['SAMLRequest'];
      if (message == null) {
        throw TomSamlException(
          'saml.request.malformed',
          'The form carries no SAMLRequest.',
        );
      }
      document = TomSamlXml.parse(
        message,
        kind: TomSamlMessageKind.request,
        roots: const {'AuthnRequest'},
      );
      relayState = form['RelayState'];
    }
    final root = document.rootElement;
    final entityId = _issuerOf(root);
    final provider = await identityProvider.serviceProviders.byEntityId(
      issuer,
      entityId,
    );
    if (provider == null) {
      throw TomSamlException(
        'saml.sso.unknown_provider',
        'No service provider is registered with the entity id "$entityId".',
      );
    }
    await _requireEnabled(issuer, provider);

    final signed = isRedirect
        ? TomSamlRedirectBinding.isSigned(rawQuery!)
        : TomXmlSignatureVerifier.signatureOf(root) != null;
    final required =
        provider.requireSignedRequests ||
        await identityProvider.settings.requireSignedRequests(issuer);
    if (required || signed) {
      if (isRedirect) {
        TomSamlRedirectBinding.verifySignature(rawQuery!, provider.signingKeys);
      } else {
        TomXmlSignatureVerifier(provider.signingKeys).verifyMessage(document);
      }
    }

    final endpoint = issuer.endpoint(TomSamlIdentityProvider.paths['sso']!);
    final destination = root.getAttribute('Destination');
    if (destination != endpoint && (destination != null || signed)) {
      throw TomSamlException(
        'saml.sso.wrong_destination',
        'The request is addressed to "$destination", not to $endpoint.',
      );
    }
    _requireFresh(root);
    final id = root.getAttribute('ID') ?? '';
    if (id.isEmpty) {
      throw TomSamlException(
        'saml.sso.missing_id',
        'The request carries no ID to answer.',
      );
    }
    final acs = _assertionConsumerService(provider, root);

    final policy = _child(root, TomSamlNames.protocol, 'NameIDPolicy');
    final context = _child(
      root,
      TomSamlNames.protocol,
      'RequestedAuthnContext',
    );
    return _Asked(
      provider: provider,
      acs: acs,
      requestId: id,
      relayState: relayState,
      forceAuthn: root.getAttribute('ForceAuthn') == 'true',
      isPassive: root.getAttribute('IsPassive') == 'true',
      contexts: [
        if (context != null)
          for (final ref in context.childElements)
            if (ref.name.local == 'AuthnContextClassRef') ref.innerText.trim(),
      ],
      nameIdFormat: policy?.getAttribute('Format'),
    );
  }

  Future<void> _requireEnabled(
    TomOidcIssuer issuer,
    TomSamlServiceProvider provider,
  ) async {
    if (!provider.active) {
      throw TomSamlException(
        'saml.sso.provider_disabled',
        'The service provider ${provider.entityId} is disabled.',
      );
    }
    if (!await identityProvider.serviceProviders.applicationEnabled(
      issuer,
      provider.applicationId,
    )) {
      throw TomSamlException(
        'saml.sso.application_disabled',
        'The application of the service provider ${provider.entityId} is '
            'disabled.',
      );
    }
  }

  String _issuerOf(XmlElement root) {
    final issuer = _child(root, TomSamlNames.assertion, 'Issuer');
    final value = issuer?.innerText.trim() ?? '';
    if (value.isEmpty) {
      throw TomSamlException(
        'saml.sso.missing_issuer',
        'The request names no Issuer.',
      );
    }
    return value;
  }

  void _requireFresh(XmlElement root) {
    final instant = DateTime.tryParse(root.getAttribute('IssueInstant') ?? '');
    final now = tomNow();
    final skew = identityProvider.clockSkew;
    if (instant == null ||
        instant.isAfter(now.add(skew)) ||
        instant.isBefore(
          now.subtract(identityProvider.requestLifetime).subtract(skew),
        )) {
      throw TomSamlException(
        'saml.sso.stale',
        'The request was issued at ${root.getAttribute('IssueInstant')}, '
            'outside the request lifetime and the clock skew.',
      );
    }
  }

  TomSamlEndpoint _assertionConsumerService(
    TomSamlServiceProvider provider,
    XmlElement root,
  ) {
    final url = root.getAttribute('AssertionConsumerServiceURL');
    final indexText = root.getAttribute('AssertionConsumerServiceIndex');
    final index = indexText == null ? null : int.tryParse(indexText);
    if (indexText != null && index == null) {
      throw TomSamlException(
        'saml.sso.unknown_acs',
        'The AssertionConsumerServiceIndex "$indexText" is no number.',
      );
    }
    final acs = url == null && index == null
        ? provider.defaultAssertionConsumerService
        : provider.assertionConsumerService(location: url, index: index);
    if (acs == null) {
      throw TomSamlException(
        'saml.sso.unknown_acs',
        'The assertion consumer service the request names is not registered '
            'for ${provider.entityId}.',
      );
    }
    final binding = root.getAttribute('ProtocolBinding');
    if (binding != null && binding != TomSamlNames.postBinding) {
      throw TomSamlException(
        'saml.sso.unsupported_binding',
        'The request asks for the response by $binding; this identity '
            'provider answers by the HTTP-POST binding.',
      );
    }
    _requirePost(acs);
    return acs;
  }

  void _requirePost(TomSamlEndpoint acs) {
    if (acs.binding != TomSamlNames.postBinding) {
      throw TomSamlException(
        'saml.sso.unsupported_binding',
        'The assertion consumer service ${acs.location} is of the binding '
            '${acs.binding}; this identity provider answers by the HTTP-POST '
            'binding.',
      );
    }
  }

  // -------------------------------------------------------------------------
  // The sign-on
  // -------------------------------------------------------------------------

  Future<Response> _signOn(
    TomOidcIssuer issuer,
    Request request,
    _Asked asked,
  ) async {
    final authentication = identityProvider.userAuthentication;
    if (authentication == null) {
      throw TomSamlException(
        'saml.sso.not_configured',
        'The identity provider has no user authentication installed.',
      );
    }
    final provider = asked.provider;
    final signer = (await identityProvider.keys.published(
      issuer,
    )).where((key) => key.isActive).firstOrNull;
    if (signer == null) {
      throw TomSamlException(
        'saml.sso.no_signing_key',
        'The identity provider of ${issuer.issuer} has no active signing key.',
      );
    }
    if (provider.wantAssertionsEncrypted &&
        provider.encryptionCertificates.isEmpty) {
      throw TomSamlException(
        'saml.sso.no_encryption_certificate',
        'The service provider ${provider.entityId} wants encrypted assertions '
            'and registered no encryption certificate.',
      );
    }
    try {
      final requested = asked.nameIdFormat;
      if (requested != null &&
          requested != TomSamlNameIdFormat.unspecified.uri &&
          requested != provider.nameIdFormat.uri) {
        throw TomSamlStatusRefusal(
          'saml.sso.name_id_policy',
          TomSamlStatus.requester,
          TomSamlStatus.invalidNameIdPolicy,
          'The provider is registered for ${provider.nameIdFormat.uri}.',
        );
      }
      final interaction = await authentication.authenticate(
        TomSamlAuthenticationRequest(
          issuer: issuer,
          serviceProvider: provider,
          request: request,
          forceAuthn: asked.forceAuthn,
          isPassive: asked.isPassive,
          requestedContexts: asked.contexts,
        ),
      );
      final TomOidcAuthenticatedUser user;
      switch (interaction) {
        case TomOidcInteractionRequired(:final response):
          if (asked.isPassive) {
            throw TomSamlStatusRefusal(
              'saml.sso.no_passive',
              TomSamlStatus.responder,
              TomSamlStatus.noPassive,
              'The user cannot be signed in without interaction.',
            );
          }
          // The request stays unanswered: the sign-in page sends the browser
          // back with it once the user has signed in.
          return response;
        case TomOidcInteractionRefused(:final error):
          if (asked.isPassive && _interactionErrors.contains(error)) {
            throw TomSamlStatusRefusal(
              'saml.sso.no_passive',
              TomSamlStatus.responder,
              TomSamlStatus.noPassive,
              'The user cannot be signed in without interaction.',
            );
          }
          throw TomSamlStatusRefusal(
            'saml.sso.authn_failed',
            TomSamlStatus.responder,
            TomSamlStatus.authnFailed,
            'The sign-in was refused ($error).',
          );
        case TomOidcSignedIn(user: final signedIn):
          user = signedIn;
      }
      final requestId = asked.requestId;
      if (requestId != null &&
          !await identityProvider.protocolState.acceptOnce(
            TomProtocolStateKind.authenticationRequest,
            '${provider.entityId} $requestId',
            lifetime: identityProvider.requestLifetime,
          )) {
        throw TomSamlException(
          'saml.sso.replayed',
          'The request $requestId of ${provider.entityId} was answered before.',
        );
      }
      if (!await authentication.mayAccess(issuer, provider, user)) {
        throw TomSamlStatusRefusal(
          'saml.sso.access_denied',
          TomSamlStatus.requester,
          TomSamlStatus.requestDenied,
          'The user has no access to the provider\'s application.',
        );
      }
      final claims = await identityProvider.claims.claimsFor(
        issuer,
        provider,
        user,
      );
      final nameId = await _nameIdOf(issuer, provider, user, claims);
      final now = tomNow();
      final sessionIndex = TomSamlNameIds.randomId();
      final document = TomSamlSignOnResponse.build(
        issuer: issuer.issuer,
        serviceProvider: provider.entityId,
        destination: asked.acs.location,
        inResponseTo: requestId,
        nameId: nameId,
        nameIdFormat: provider.nameIdFormat,
        authnInstant: user.authTime,
        authnContextClass: TomSamlAuthnContext.classOf(user),
        sessionIndex: sessionIndex,
        attributes: claims.attributesFor(provider),
        now: now,
        lifetime: await identityProvider.settings.assertionLifetime(issuer),
      );
      _signAndSeal(document, provider, signer);
      final sessionId = user.sessionId;
      if (sessionId != null) {
        await identityProvider.participants.record(
          issuer,
          TomSamlParticipant(
            sessionId: sessionId,
            serviceProvider: provider.id,
            nameId: nameId,
            nameIdFormat: provider.nameIdFormat,
            sessionIndex: sessionIndex,
            subject: user.subject,
          ),
        );
      }
      await identityProvider.audit.record(
        TomSamlEvent(
          name: 'saml.signOn',
          issuer: issuer.issuer,
          serviceProvider: provider.entityId,
          subject: user.subject,
          detail: requestId == null ? 'idp-initiated' : 'sp-initiated',
        ),
      );
      return postForm(
        asked.acs.location,
        document.toXmlString(),
        relayState: asked.relayState,
      );
    } on TomSamlStatusRefusal catch (refusal) {
      await identityProvider.audit.record(
        TomSamlEvent(
          name: 'saml.signOnRefused',
          issuer: issuer.issuer,
          serviceProvider: provider.entityId,
          outcome: TomAuditOutcome.denied,
          reason: refusal.key,
        ),
      );
      final document = TomSamlSignOnResponse.buildStatus(
        issuer: issuer.issuer,
        destination: asked.acs.location,
        inResponseTo: asked.requestId,
        status: refusal.status,
        secondStatus: refusal.secondStatus,
        now: tomNow(),
      );
      TomXmlSignatureVerifier.signEnveloped(
        document.rootElement,
        signer.privateKey,
        certificate: signer.certificate,
      );
      return postForm(
        asked.acs.location,
        document.toXmlString(),
        relayState: asked.relayState,
      );
    }
  }

  static const Set<String> _interactionErrors = {
    'login_required',
    'interaction_required',
    'consent_required',
  };

  Future<String> _nameIdOf(
    TomOidcIssuer issuer,
    TomSamlServiceProvider provider,
    TomOidcAuthenticatedUser user,
    TomSamlSubjectClaims claims,
  ) async {
    switch (provider.nameIdFormat) {
      case TomSamlNameIdFormat.persistent:
        final secrets = identityProvider.nameIdSecrets;
        if (secrets == null) {
          throw TomSamlException(
            'saml.sso.no_name_id_secret',
            'The identity provider has no NameID secret for persistent '
                'NameIDs.',
          );
        }
        return TomSamlNameIds.persistent(
          await secrets.secretFor(issuer),
          user.subject,
          provider.entityId,
        );
      case TomSamlNameIdFormat.transient:
        return TomSamlNameIds.transient();
      case TomSamlNameIdFormat.emailAddress:
        final email = claims.email;
        if (email == null || email.isEmpty) {
          throw TomSamlStatusRefusal(
            'saml.sso.name_id_unavailable',
            TomSamlStatus.responder,
            TomSamlStatus.invalidNameIdPolicy,
            'The user has no verified e-mail for the provider\'s NameID.',
          );
        }
        return email;
      case TomSamlNameIdFormat.unspecified:
        final attribute = provider.nameIdAttribute;
        final value = attribute == null ? null : claims.claims[attribute];
        final text = value is Iterable ? value.firstOrNull : value;
        if (text == null || '$text'.isEmpty) {
          throw TomSamlStatusRefusal(
            'saml.sso.name_id_unavailable',
            TomSamlStatus.responder,
            TomSamlStatus.invalidNameIdPolicy,
            'The user has no value of "$attribute" for the provider\'s '
                'NameID.',
          );
        }
        return '$text';
    }
  }

  /// Signs the assertion where the provider wants it signed, encrypts it
  /// where it wants it encrypted, and signs the response where it wants that
  /// or the assertion is unsigned — in that order, so each signature covers
  /// what the provider verifies.
  void _signAndSeal(
    XmlDocument document,
    TomSamlServiceProvider provider,
    TomSamlSigningCredential signer,
  ) {
    final response = document.rootElement;
    final assertion = response.childElements.firstWhere(
      (e) => e.name.local == 'Assertion',
    );
    if (provider.wantAssertionsSigned) {
      TomXmlSignatureVerifier.signEnveloped(
        assertion,
        signer.privateKey,
        certificate: signer.certificate,
      );
    }
    if (provider.wantAssertionsEncrypted) {
      final encrypted = TomXmlEncryption.encryptAssertion(
        assertion,
        TomSamlCertificates.publicKeyOf(
          provider.entityId,
          provider.encryptionCertificates.first,
        ),
      );
      assertion.replace(encrypted);
    }
    if (provider.wantResponsesSigned || !provider.wantAssertionsSigned) {
      TomXmlSignatureVerifier.signEnveloped(
        response,
        signer.privateKey,
        certificate: signer.certificate,
      );
    }
  }

  // -------------------------------------------------------------------------
  // The HTTP-POST binding, outbound
  // -------------------------------------------------------------------------

  /// The script that submits the form, and its hash the content security
  /// policy admits.
  static const String _submit = 'document.forms[0].submit();';

  static final String _submitHash = base64.encode(
    crypto.sha256.convert(utf8.encode(_submit)).bytes,
  );

  /// The HTTP-POST binding's answer (SAML Bindings 2.0, section 3.5): a page
  /// whose form posts [xml] as `SAMLResponse` — and [relayState] as
  /// `RelayState` — to [destination], submitted by the one script the
  /// content security policy admits, with a button for a browser without
  /// scripts. Never cached, framed or referred.
  static Response postForm(
    String destination,
    String xml, {
    String? relayState,
    String parameter = 'SAMLResponse',
  }) {
    final value = base64.encode(utf8.encode(xml));
    final body = StringBuffer()
      ..write('<!DOCTYPE html><html><head><meta charset="utf-8">')
      ..write('<title>Signing in</title></head><body>')
      ..write('<form method="post" action="${_html(destination)}">')
      ..write('<input type="hidden" name="$parameter" value="$value">');
    if (relayState != null) {
      body.write(
        '<input type="hidden" name="RelayState" value="${_html(relayState)}">',
      );
    }
    body
      ..write('<noscript><button type="submit">Continue</button></noscript>')
      ..write('</form><script>$_submit</script></body></html>');
    return Response.ok(
      body.toString(),
      headers: {
        'content-type': 'text/html; charset=utf-8',
        'cache-control': 'no-store',
        'pragma': 'no-cache',
        'referrer-policy': 'no-referrer',
        'x-content-type-options': 'nosniff',
        'content-security-policy':
            "default-src 'none'; script-src 'sha256-$_submitHash'; "
            'form-action ${_formAction(destination)}; '
            "frame-ancestors 'none'; base-uri 'none'",
      },
    );
  }

  /// The `form-action` source of [destination]: the URL without its query
  /// and fragment, else its origin when the URL holds a character a source
  /// may not.
  static String _formAction(String destination) {
    final uri = Uri.parse(destination);
    final withoutQuery = uri.replace(query: '', fragment: '').toString();
    final trimmed = withoutQuery.endsWith('?')
        ? withoutQuery.substring(0, withoutQuery.length - 1)
        : withoutQuery;
    if (RegExp(r"[\s;,']").hasMatch(trimmed)) return uri.origin;
    return trimmed;
  }

  static String _html(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');

  /// The `application/x-www-form-urlencoded` body of [request], each
  /// parameter once; `saml.request.malformed` for another content type, a
  /// malformed body or a parameter sent twice.
  static Future<Map<String, String>> readForm(Request request) async {
    final type = request.headers['content-type'] ?? '';
    if (!type.toLowerCase().startsWith('application/x-www-form-urlencoded')) {
      throw TomSamlException(
        'saml.request.malformed',
        'The request must be application/x-www-form-urlencoded.',
      );
    }
    final body = await request.readAsString();
    if (body.length > TomSamlXml.maxMessageBytes * 2) {
      throw TomSamlException(
        'saml.request.malformed',
        'The form is larger than the message limit.',
      );
    }
    final form = <String, String>{};
    try {
      for (final pair in body.split('&')) {
        if (pair.isEmpty) continue;
        final equals = pair.indexOf('=');
        final name = Uri.decodeQueryComponent(
          equals < 0 ? pair : pair.substring(0, equals),
        );
        if (form.containsKey(name)) {
          throw TomSamlException(
            'saml.request.malformed',
            'The form carries $name twice.',
          );
        }
        form[name] = equals < 0
            ? ''
            : Uri.decodeQueryComponent(pair.substring(equals + 1));
      }
    } on ArgumentError catch (error) {
      throw TomSamlException(
        'saml.request.malformed',
        'The form is not URL-encoded.',
        rootException: error,
      );
    }
    return form;
  }

  static XmlElement? _child(XmlElement parent, String namespace, String local) {
    for (final child in parent.childElements) {
      if (child.name.local == local && child.name.namespaceUri == namespace) {
        return child;
      }
    }
    return null;
  }
}

/// The `Response` documents the single sign-on service answers with, before
/// their signatures.
abstract final class TomSamlSignOnResponse {
  /// The unspecified attribute name format.
  static const String basicNameFormat =
      'urn:oasis:names:tc:SAML:2.0:attrname-format:basic';

  /// The URI attribute name format.
  static const String uriNameFormat =
      'urn:oasis:names:tc:SAML:2.0:attrname-format:uri';

  /// A `samlp:Response` of [issuer] to [destination] with exactly one
  /// `saml:Assertion` for [serviceProvider]: a fresh `ID` each, `InResponseTo`
  /// where the sign-on answers a request, the NameID [nameId] of
  /// [nameIdFormat], a bearer `SubjectConfirmation` for [destination] until
  /// [now] + [lifetime], `Conditions` from [now] for [lifetime] restricted to
  /// the audience [serviceProvider], an `AuthnStatement` with [authnInstant],
  /// [sessionIndex] and [authnContextClass], and an `AttributeStatement` of
  /// [attributes] (none when empty; a name with a `:` in the URI name format,
  /// else the basic one).
  static XmlDocument build({
    required String issuer,
    required String serviceProvider,
    required String destination,
    required String? inResponseTo,
    required String nameId,
    required TomSamlNameIdFormat nameIdFormat,
    required DateTime authnInstant,
    required String authnContextClass,
    required String sessionIndex,
    required Map<String, List<String>> attributes,
    required DateTime now,
    required Duration lifetime,
  }) {
    final until = _instant(now.add(lifetime));
    final inResponse = inResponseTo == null
        ? ''
        : ' InResponseTo="${_attr(inResponseTo)}"';
    final buffer = StringBuffer()
      ..write('<samlp:Response xmlns:samlp="${TomSamlNames.protocol}" ')
      ..write('ID="${TomSamlNameIds.randomId()}" Version="2.0" ')
      ..write('IssueInstant="${_instant(now)}" ')
      ..write('Destination="${_attr(destination)}"$inResponse>')
      ..write('<saml:Issuer xmlns:saml="${TomSamlNames.assertion}">')
      ..write('${_text(issuer)}</saml:Issuer>')
      ..write(
        '<samlp:Status><samlp:StatusCode Value="${TomSamlStatus.success}"/>',
      )
      ..write('</samlp:Status>')
      ..write('<saml:Assertion xmlns:saml="${TomSamlNames.assertion}" ')
      ..write('ID="${TomSamlNameIds.randomId()}" Version="2.0" ')
      ..write('IssueInstant="${_instant(now)}">')
      ..write('<saml:Issuer>${_text(issuer)}</saml:Issuer>')
      ..write('<saml:Subject>')
      ..write('<saml:NameID Format="${nameIdFormat.uri}"')
      ..write(
        nameIdFormat == TomSamlNameIdFormat.persistent ||
                nameIdFormat == TomSamlNameIdFormat.transient
            ? ' NameQualifier="${_attr(issuer)}" '
                  'SPNameQualifier="${_attr(serviceProvider)}"'
            : '',
      )
      ..write('>${_text(nameId)}</saml:NameID>')
      ..write('<saml:SubjectConfirmation Method="${TomSamlNames.bearer}">')
      ..write('<saml:SubjectConfirmationData$inResponse ')
      ..write('NotOnOrAfter="$until" Recipient="${_attr(destination)}"/>')
      ..write('</saml:SubjectConfirmation></saml:Subject>')
      ..write('<saml:Conditions NotBefore="${_instant(now)}" ')
      ..write('NotOnOrAfter="$until">')
      ..write('<saml:AudienceRestriction><saml:Audience>')
      ..write('${_text(serviceProvider)}</saml:Audience>')
      ..write('</saml:AudienceRestriction></saml:Conditions>')
      ..write('<saml:AuthnStatement AuthnInstant="${_instant(authnInstant)}" ')
      ..write('SessionIndex="${_attr(sessionIndex)}">')
      ..write('<saml:AuthnContext><saml:AuthnContextClassRef>')
      ..write('${_text(authnContextClass)}</saml:AuthnContextClassRef>')
      ..write('</saml:AuthnContext></saml:AuthnStatement>');
    if (attributes.isNotEmpty) {
      buffer.write('<saml:AttributeStatement>');
      for (final MapEntry(key: name, value: values) in attributes.entries) {
        final format = name.contains(':') ? uriNameFormat : basicNameFormat;
        buffer.write(
          '<saml:Attribute Name="${_attr(name)}" NameFormat="$format">',
        );
        for (final value in values) {
          buffer.write(
            '<saml:AttributeValue>${_text(value)}</saml:AttributeValue>',
          );
        }
        buffer.write('</saml:Attribute>');
      }
      buffer.write('</saml:AttributeStatement>');
    }
    buffer.write('</saml:Assertion></samlp:Response>');
    return XmlDocument.parse(buffer.toString());
  }

  /// A `samlp:Response` of [issuer] to [destination] carrying no assertion,
  /// only [status] with [secondStatus] — a refusal the provider can show.
  static XmlDocument buildStatus({
    required String issuer,
    required String destination,
    required String? inResponseTo,
    required String status,
    String? secondStatus,
    required DateTime now,
  }) {
    final inResponse = inResponseTo == null
        ? ''
        : ' InResponseTo="${_attr(inResponseTo)}"';
    final second = secondStatus == null
        ? ''
        : '<samlp:StatusCode Value="$secondStatus"/>';
    return XmlDocument.parse(
      '<samlp:Response xmlns:samlp="${TomSamlNames.protocol}" '
      'ID="${TomSamlNameIds.randomId()}" Version="2.0" '
      'IssueInstant="${_instant(now)}" '
      'Destination="${_attr(destination)}"$inResponse>'
      '<saml:Issuer xmlns:saml="${TomSamlNames.assertion}">'
      '${_text(issuer)}</saml:Issuer>'
      '<samlp:Status><samlp:StatusCode Value="$status">$second'
      '</samlp:StatusCode></samlp:Status>'
      '</samlp:Response>',
    );
  }

  static String _instant(DateTime instant) =>
      '${instant.toUtc().toIso8601String().substring(0, 19)}Z';

  static String _text(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  static String _attr(String value) => _text(value).replaceAll('"', '&quot;');
}
