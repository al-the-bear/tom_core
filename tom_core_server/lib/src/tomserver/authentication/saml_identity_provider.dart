/// The SAML 2.0 identity provider as a protocol feature of tom_core_server:
/// each tenant's issuer `https://<host>/t/<segment>` is also its SAML entity
/// id, and its identity-provider endpoints are under `<issuer>/saml/`.
///
/// ```dart
/// TomProtocolFeatures.install([
///   TomSamlIdentityProvider(serviceProviders: registry),
/// ]);
/// ```
///
/// It is off until installed. Installed, it mounts
/// `GET /t/<segment>/saml/metadata` — the tenant's signed identity-provider
/// metadata ([TomSamlIdentityProviderMetadata]) — for every issuer
/// [TomOidcIssuerResolver] resolves whose tenant's switch
/// ([TomSamlIdentityProviderSwitch]) is on; an unknown segment and a
/// switched-off tenant answer `404`. The metadata names the single sign-on
/// service (`sso`) and the single logout service (`slo`) under the issuer
/// ([TomSamlIdentityProvider.paths]) for both the HTTP-Redirect and the
/// HTTP-POST binding.
library;

import 'dart:math';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:xml/xml.dart';

import '../endpoints/protocol_feature.dart';
import '../ratelimit/rate_limit.dart';
import '../ratelimit/rate_limit_operations.dart';
import 'authorization_server_hooks.dart';
import 'protocol_state.dart';
import 'saml_identity_provider_hooks.dart';
import 'saml_single_logout.dart';
import 'saml_single_sign_on.dart';
import 'sessions.dart';
import 'saml_provider.dart';
import 'saml_tenant_keys.dart';
import 'saml_xml_signature.dart';

/// The SAML identity provider; see the library documentation.
class TomSamlIdentityProvider extends TomProtocolFeature {
  /// The identity provider over its hooks; each defaults to its reference
  /// implementation, the service-provider registry to an empty one.
  TomSamlIdentityProvider({
    this.issuers = const TomTenantOidcIssuerResolver(),
    TomSamlServiceProviderRegistry? serviceProviders,
    TomSamlIdentityProviderSwitch? protocolSwitch,
    this.settings = const TomStaticSamlIdentityProviderSettings(),
    this.keys = const TomTenantSamlIdentityProviderKeys(),
    this.audit = const TomAuditTrailSamlAuditSink(),
    this.rateLimitClasses = const TomDefaultSamlRateLimitClasses(),
    this.userAuthentication,
    this.claims = const TomMapSamlClaimsProvider({}),
    TomSamlParticipants? participants,
    this.metadataValidity = const Duration(days: 7),
    this.errorPages = const TomPlainTextSamlErrorPages(),
    this.nameIdSecrets,
    TomProtocolStateStore? protocolState,
    this.clockSkew = const Duration(seconds: 60),
    this.requestLifetime = const Duration(minutes: 5),
    TomSessions? sessions,
    this.logoutLifetime = const Duration(minutes: 10),
  }) : _sessions = sessions,
       protocolState = protocolState ?? TomMemoryProtocolStateStore(),
       serviceProviders =
           serviceProviders ?? TomMemorySamlServiceProviderRegistry(),
       protocolSwitch = protocolSwitch ?? TomStaticSamlIdentityProviderSwitch(),
       participants = participants ?? TomMemorySamlParticipants();

  /// The feature's name.
  static const String featureName = 'saml-identity-provider';

  /// The paths of the endpoints under an issuer.
  static const Map<String, String> paths = {
    'metadata': 'saml/metadata',
    'sso': 'saml/sso',
    'slo': 'saml/slo',
    'start': 'saml/start',
    'logout': 'saml/logout',
  };

  /// The content type of SAML metadata (SAML Metadata 2.0, appendix A).
  static const String metadataContentType = 'application/samlmetadata+xml';

  /// Which issuer a request names.
  final TomOidcIssuerResolver issuers;

  /// The registered service providers.
  final TomSamlServiceProviderRegistry serviceProviders;

  /// Whether a tenant's identity provider answers at all.
  final TomSamlIdentityProviderSwitch protocolSwitch;

  /// A tenant's settings: signed requests, the assertion lifetime.
  final TomSamlIdentityProviderSettings settings;

  /// The tenants' signing keys.
  final TomSamlIdentityProviderKeys keys;

  /// Where the SAML events go.
  final TomSamlAuditSink audit;

  /// The rate-limit class of each endpoint.
  final TomSamlRateLimitClasses rateLimitClasses;

  /// Signs the user in for a sign-on; `null` until the single sign-on
  /// service is used.
  final TomSamlUserAuthentication? userAuthentication;

  /// The claims an assertion's attributes are mapped from.
  final TomSamlClaimsProvider claims;

  /// The sign-ons each session holds, which single logout reads.
  final TomSamlParticipants participants;

  /// How long published metadata is valid (`validUntil`).
  final Duration metadataValidity;

  /// The pages a refused sign-on is answered with.
  final TomSamlErrorPages errorPages;

  /// The secrets persistent NameIDs are derived under; `null`: a provider of
  /// the persistent format is refused (`saml.sso.no_name_id_secret`).
  final TomSamlNameIdSecrets? nameIdSecrets;

  /// Where the ids of answered requests are kept, each accepted once; one
  /// process's memory unless a shared store is given (a cluster needs
  /// `TomSqlProtocolStateStore`).
  final TomProtocolStateStore protocolState;

  /// The clock skew allowed between the provider and this server.
  final Duration clockSkew;

  /// How long after its `IssueInstant` a request is answered.
  final Duration requestLifetime;

  final TomSessions? _sessions;

  /// The sessions single logout ends: the ones given, else the installed
  /// `TomSessions.current`; `null`: single logout ends none (the
  /// application's own sign-out does).
  TomSessions? get sessions => _sessions ?? TomSessions.current;

  /// How long a single logout waits for each provider's answer.
  final Duration logoutLifetime;

  @override
  String get name => featureName;

  @override
  void mountRoutes(Router router) {
    router.get(
      '/t/<segment>/${paths['metadata']}',
      (Request request, String segment) => metadataResponse(segment),
    );
    for (final method in ['GET', 'POST']) {
      router.add(
        method,
        '/t/<segment>/${paths['sso']}',
        (Request request, String segment) =>
            TomSamlSingleSignOn(this).handle(request, segment),
      );
    }
    for (final method in ['GET', 'POST']) {
      router.add(
        method,
        '/t/<segment>/${paths['slo']}',
        (Request request, String segment) =>
            TomSamlSingleLogout(this).handle(request, segment),
      );
    }
    router.get(
      '/t/<segment>/${paths['logout']}',
      (Request request, String segment) =>
          TomSamlSingleLogout(this).signOut(request, segment),
    );
    router.get(
      '/t/<segment>/${paths['start']}/<provider>',
      (Request request, String segment, String provider) =>
          TomSamlSingleSignOn(this).start(request, segment, provider),
    );
  }

  static const Map<String, Object?> _segment = {
    'name': 'segment',
    'in': 'path',
    'required': true,
    'schema': {'type': 'string'},
  };

  @override
  Map<String, Map<String, Object?>> get openApiPaths => {
    '/t/{segment}/${paths['sso']}': {
      for (final method in ['get', 'post'])
        method: {
          'operationId': '${TomSamlOperations.singleSignOn}_$method',
          'summary':
              'The single sign-on service: an AuthnRequest by the '
              '${method == 'get' ? 'HTTP-Redirect' : 'HTTP-POST'} binding, '
              'answered by the HTTP-POST binding.',
          'parameters': [_segment],
          'responses': {
            '200': {
              'description':
                  'The form posting the Response to the assertion consumer '
                  'service, or the sign-in page.',
            },
            '400': {'description': 'The error page of a refused request.'},
            '404': {
              'description':
                  'No issuer at this path, or its SAML identity provider is '
                  'off.',
            },
          },
        },
    },
    '/t/{segment}/${paths['slo']}': {
      for (final method in ['get', 'post'])
        method: {
          'operationId': '${TomSamlOperations.singleLogout}_$method',
          'summary':
              'The single logout service: a LogoutRequest or LogoutResponse '
              'by the ${method == 'get' ? 'HTTP-Redirect' : 'HTTP-POST'} '
              'binding.',
          'parameters': [_segment],
          'responses': {
            '200': {
              'description':
                  'The form posting the next LogoutRequest or the '
                  'LogoutResponse.',
            },
            '302': {
              'description':
                  'The next LogoutRequest or the LogoutResponse by the '
                  'HTTP-Redirect binding, or the return URL.',
            },
            '400': {'description': 'The error page of a refused message.'},
            '404': {
              'description':
                  'No issuer at this path, or its SAML identity provider is '
                  'off.',
            },
          },
        },
    },
    '/t/{segment}/${paths['logout']}': {
      'get': {
        'operationId': '${TomSamlOperations.singleLogout}_signOut',
        'summary':
            'The application\'s sign-out: single logout of the browser\'s '
            'session, then back to the return URL.',
        'parameters': [
          _segment,
          {
            'name': 'return',
            'in': 'query',
            'required': false,
            'schema': {'type': 'string'},
          },
        ],
        'responses': {
          '200': {'description': 'The form posting a LogoutRequest.'},
          '302': {
            'description':
                'A LogoutRequest by the HTTP-Redirect binding, or the return '
                'URL.',
          },
          '400': {'description': 'A return URL outside the issuer\'s origin.'},
          '404': {
            'description':
                'No issuer at this path, or its SAML identity provider is off.',
          },
        },
      },
    },
    '/t/{segment}/${paths['start']}/{provider}': {
      'get': {
        'operationId': '${TomSamlOperations.singleSignOn}_start',
        'summary':
            'An IdP-initiated sign-on: an unsolicited Response to the '
            'provider, where its IdP-initiated sign-on is on.',
        'parameters': [
          _segment,
          {
            'name': 'provider',
            'in': 'path',
            'required': true,
            'schema': {'type': 'string'},
          },
          {
            'name': 'RelayState',
            'in': 'query',
            'required': false,
            'schema': {'type': 'string'},
          },
        ],
        'responses': {
          '200': {'description': 'The form posting the Response.'},
          '400': {'description': 'The error page of a refused sign-on.'},
          '404': {
            'description':
                'No issuer at this path, or its SAML identity provider is off.',
          },
        },
      },
    },
    '/t/{segment}/${paths['metadata']}': {
      'get': {
        'operationId': TomSamlOperations.metadata,
        'summary': 'The tenant\'s signed SAML identity-provider metadata.',
        'parameters': [
          {
            'name': 'segment',
            'in': 'path',
            'required': true,
            'schema': {'type': 'string'},
          },
        ],
        'responses': {
          '200': {'description': 'The metadata ($metadataContentType).'},
          '404': {
            'description':
                'No issuer at this path, or its SAML identity provider is off.',
          },
        },
      },
    },
  };

  /// The metadata response of the issuer [segment] names: `404` for none or
  /// a switched-off tenant, `503` when the tenant holds no active signing
  /// key.
  Future<Response> metadataResponse(String segment) =>
      atIssuer(segment, TomSamlOperations.metadata, (issuer) async {
        final document = await metadata(issuer);
        if (document == null) {
          return Response(
            503,
            body: 'The identity provider has no signing key.',
            headers: const {'content-type': 'text/plain; charset=utf-8'},
          );
        }
        return Response.ok(
          document.toXmlString(),
          headers: const {
            'content-type': '$metadataContentType; charset=utf-8',
            'cache-control': 'public, max-age=300',
          },
        );
      });

  /// Single logout of [sessionId] at [issuer], started by the identity
  /// provider — the application's sign-out: a `LogoutRequest` to each
  /// provider signed on in the session through the browser, then the session
  /// ends and the browser goes to [returnUrl]. Answer the browser with the
  /// response; it runs in [issuer]'s tenant.
  Future<Response> logout(
    TomOidcIssuer issuer,
    String sessionId, {
    required String returnUrl,
  }) {
    Future<Response> run() => TomSamlSingleLogout(
      this,
    ).logout(issuer, sessionId, returnUrl: returnUrl);
    final tenant = issuer.tenant;
    return tenant == null ? run() : TomTenantContext.run(tenant, run);
  }

  /// [issuer]'s metadata, signed with its active key; `null` when it holds
  /// none.
  Future<XmlDocument?> metadata(TomOidcIssuer issuer) async {
    final published = await keys.published(issuer);
    final signer = published.where((key) => key.isActive).firstOrNull;
    if (signer == null) return null;
    final document = TomSamlIdentityProviderMetadata.build(
      entityId: issuer.issuer,
      singleSignOnUrl: issuer.endpoint(paths['sso']!),
      singleLogoutUrl: issuer.endpoint(paths['slo']!),
      certificates: [for (final key in published) key.certificate],
      wantAuthnRequestsSigned: await settings.requireSignedRequests(issuer),
      validUntil: tomNow().add(metadataValidity),
    );
    TomXmlSignatureVerifier.signEnveloped(
      document.rootElement,
      signer.privateKey,
      certificate: signer.certificate,
    );
    return document;
  }

  /// Serves one request of [operation] at the issuer [segment] names: the
  /// rate limit counted first, then [handler] with the issuer, in its
  /// tenant's context. No issuer at that path, and a tenant whose switch is
  /// off, answer a plain `404`.
  Future<Response> atIssuer(
    String segment,
    String operation,
    Future<Response> Function(TomOidcIssuer issuer) handler,
  ) async {
    final limited = await rateLimited(operation);
    if (limited != null) return limited;
    final issuer = await issuers.resolve(segment);
    if (issuer == null || !await protocolSwitch.isEnabled(issuer)) {
      return Response.notFound(
        'No SAML identity provider at this path.',
        headers: const {'content-type': 'text/plain; charset=utf-8'},
      );
    }
    final tenant = issuer.tenant;
    return tenant == null
        ? handler(issuer)
        : TomTenantContext.run(tenant, () => handler(issuer));
  }

  /// Counts [operation] in its rate-limit class ([rateLimitClasses]) with the
  /// installed rate limits, and answers the refusal — `429` with
  /// `Retry-After` — or `null` when it may go on (or no limits are
  /// installed).
  Future<Response?> rateLimited(String operation) async {
    final limits = TomRateLimits.current;
    final rateLimitClass = rateLimitClasses.classOf(operation);
    if (limits == null || rateLimitClass == null) return null;
    try {
      await limits.enforce(operation, rateLimitClass: rateLimitClass);
      return null;
    } on TomRateLimitedException catch (limited) {
      return Response(
        429,
        body: 'Too many requests.',
        headers: {
          'content-type': 'text/plain; charset=utf-8',
          'retry-after': '${limited.retryAfter}',
          'cache-control': 'no-store',
        },
      );
    }
  }
}

/// The identity-provider metadata of one issuer (SAML Metadata 2.0), before
/// its signature.
abstract final class TomSamlIdentityProviderMetadata {
  /// The NameID formats an identity provider of this feature issues.
  static final List<String> nameIdFormats = [
    for (final format in TomSamlNameIdFormat.values) format.uri,
  ];

  /// An `EntityDescriptor` for [entityId] with a fresh `ID` and [validUntil],
  /// holding one `IDPSSODescriptor`: a signing `KeyDescriptor` per
  /// [certificates] (base64 DER; every published key, so a roll-over lists
  /// both), the single logout service at [singleLogoutUrl] and the single
  /// sign-on service at [singleSignOnUrl] for the HTTP-Redirect and the
  /// HTTP-POST binding each, the [nameIdFormats], and
  /// `WantAuthnRequestsSigned` as [wantAuthnRequestsSigned] — in the order
  /// the metadata schema requires.
  static XmlDocument build({
    required String entityId,
    required String singleSignOnUrl,
    required String singleLogoutUrl,
    required List<String> certificates,
    required bool wantAuthnRequestsSigned,
    required DateTime validUntil,
  }) {
    String service(String element, String binding, String location) =>
        '<md:$element Binding="$binding" Location="${_attr(location)}"/>';
    final buffer = StringBuffer()
      ..write('<md:EntityDescriptor xmlns:md="${TomSamlNames.metadata}" ')
      ..write('ID="${_id()}" entityID="${_attr(entityId)}" ')
      ..write('validUntil="${_instant(validUntil)}">')
      ..write('<md:IDPSSODescriptor ')
      ..write('WantAuthnRequestsSigned="$wantAuthnRequestsSigned" ')
      ..write('protocolSupportEnumeration="${TomSamlNames.protocol}">');
    for (final certificate in certificates) {
      buffer.write(TomSamlTenantKeys.keyDescriptor('signing', certificate));
    }
    for (final binding in [
      TomSamlNames.redirectBinding,
      TomSamlNames.postBinding,
    ]) {
      buffer.write(service('SingleLogoutService', binding, singleLogoutUrl));
    }
    for (final format in nameIdFormats) {
      buffer.write('<md:NameIDFormat>$format</md:NameIDFormat>');
    }
    for (final binding in [
      TomSamlNames.redirectBinding,
      TomSamlNames.postBinding,
    ]) {
      buffer.write(service('SingleSignOnService', binding, singleSignOnUrl));
    }
    buffer.write('</md:IDPSSODescriptor></md:EntityDescriptor>');
    return XmlDocument.parse(buffer.toString());
  }

  static final Random _random = Random.secure();

  /// An `xs:ID` no one can guess: `_` and 32 hexadecimal digits.
  static String _id() =>
      '_${List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';

  static String _instant(DateTime instant) =>
      '${instant.toUtc().toIso8601String().substring(0, 19)}Z';

  static String _attr(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('"', '&quot;');
}
