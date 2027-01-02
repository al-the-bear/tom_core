/// The hooks of the SAML 2.0 identity provider (`TomSamlIdentityProvider`),
/// each with a reference implementation for samples and tests: the
/// registered service providers, the per-tenant switch and settings, the
/// signing keys, the audit sink, the rate-limit classes, and — for the
/// single sign-on and single logout services — the user's sign-in, the
/// attributes an assertion carries and the sign-ons a session holds.
///
/// The issuers are the authorization server's ([TomOidcIssuerResolver]): a
/// tenant has one issuer for both protocols, and its SAML entity id is that
/// issuer.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart' as pc;
import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../audit/audit_record.dart';
import '../audit/audit_trail.dart';
import '../ratelimit/rate_limit_operations.dart';
import 'authorization_server_hooks.dart';
import 'saml_provider.dart';
import 'saml_tenant_keys.dart';
import 'tenant_keys.dart';

// ---------------------------------------------------------------------------
// Service providers
// ---------------------------------------------------------------------------

/// The NameID formats an identity provider issues (SAML Core 2.0, section
/// 8.3).
enum TomSamlNameIdFormat {
  /// A pairwise, stable identifier per service provider — never the account
  /// id. The default.
  persistent('urn:oasis:names:tc:SAML:2.0:nameid-format:persistent'),

  /// A fresh identifier per sign-on.
  transient('urn:oasis:names:tc:SAML:2.0:nameid-format:transient'),

  /// The user's verified e-mail address.
  emailAddress('urn:oasis:names:tc:SAML:1.1:nameid-format:emailAddress'),

  /// The value of the attribute the provider names (`nameIdAttribute`).
  unspecified('urn:oasis:names:tc:SAML:1.1:nameid-format:unspecified');

  const TomSamlNameIdFormat(this.uri);

  /// The format's URI, as `NameIDFormat` and `NameID/@Format` write it.
  final String uri;

  /// The format [uri] names, or `null` for one the identity provider does
  /// not issue.
  static TomSamlNameIdFormat? parse(String uri) {
    for (final format in values) {
      if (format.uri == uri) return format;
    }
    return null;
  }
}

/// One endpoint of a service provider: a [binding] (`TomSamlNames`
/// `postBinding` or `redirectBinding`) at [location], with the [index] an
/// assertion consumer service is named by and whether it [isDefault].
class TomSamlEndpoint {
  /// An endpoint.
  const TomSamlEndpoint({
    required this.binding,
    required this.location,
    this.index,
    this.isDefault = false,
  });

  /// The binding's URI.
  final String binding;

  /// Where it is.
  final String location;

  /// The `index` of an assertion consumer service, or `null`.
  final int? index;

  /// Whether it is the default assertion consumer service.
  final bool isDefault;

  @override
  String toString() => 'TomSamlEndpoint($binding $location)';
}

/// A service provider registered with a tenant's identity provider: a client
/// of an application (BQ-511 (c)).
class TomSamlServiceProvider {
  /// A service provider; [id] names it in counts and links (the IdP-initiated
  /// start), [entityId] in the protocol.
  const TomSamlServiceProvider({
    required this.id,
    required this.entityId,
    required this.applicationId,
    required this.assertionConsumerServices,
    this.signingCertificates = const [],
    this.encryptionCertificates = const [],
    this.singleLogoutService,
    this.nameIdFormat = TomSamlNameIdFormat.persistent,
    this.nameIdAttribute,
    this.attributeMapping = const {},
    this.wantAssertionsSigned = true,
    this.wantAssertionsEncrypted = false,
    this.requireSignedRequests = false,
    this.idpInitiated = false,
    this.active = true,
    this.wantResponsesSigned = false,
  });

  /// The registration's id, unique per tenant — a label that carries no user
  /// input.
  final String id;

  /// The provider's entity id: the `Issuer` of its requests and the audience
  /// of its assertions.
  final String entityId;

  /// The application it is a client of.
  final String applicationId;

  /// Its assertion consumer services — an assertion is posted only to one of
  /// these.
  final List<TomSamlEndpoint> assertionConsumerServices;

  /// Its signing certificates (base64 DER or PEM): what its signed requests
  /// verify against.
  final List<String> signingCertificates;

  /// Its encryption certificates: what its assertions are encrypted to.
  final List<String> encryptionCertificates;

  /// Its single logout service, or `null` for none.
  final TomSamlEndpoint? singleLogoutService;

  /// The NameID format its assertions carry; persistent by default.
  final TomSamlNameIdFormat nameIdFormat;

  /// With [TomSamlNameIdFormat.unspecified]: the attribute whose value is the
  /// NameID.
  final String? nameIdAttribute;

  /// The attributes its assertions carry: claim name to SAML attribute name.
  /// Only what is named here is sent.
  final Map<String, String> attributeMapping;

  /// Whether its assertions are signed (on by default).
  final bool wantAssertionsSigned;

  /// Whether its assertions are encrypted to its encryption certificate.
  final bool wantAssertionsEncrypted;

  /// Whether its requests must be signed.
  final bool requireSignedRequests;

  /// Whether an IdP-initiated sign-on may send it an unsolicited response
  /// (off by default, BQ-509 (a)).
  final bool idpInitiated;

  /// Whether it is active; a disabled provider is refused.
  final bool active;

  /// Whether the `Response` around the assertion is signed too. A response
  /// is always signed when its assertion is not ([wantAssertionsSigned]
  /// off), so what the provider receives is never unsigned.
  final bool wantResponsesSigned;

  /// The keys its signed requests verify against
  /// ([TomSamlCertificates.verificationKeyOf]).
  List<pc.PublicKey> get signingKeys => [
    for (final certificate in signingCertificates)
      TomSamlCertificates.verificationKeyOf(entityId, certificate),
  ];

  /// The assertion consumer service [location] (and, when given, [index])
  /// names, or `null` when none is registered so.
  TomSamlEndpoint? assertionConsumerService({String? location, int? index}) {
    for (final service in assertionConsumerServices) {
      if (location != null && service.location != location) continue;
      if (index != null && service.index != index) continue;
      if (location == null && index == null) continue;
      return service;
    }
    return null;
  }

  /// The default assertion consumer service: the one marked, else the first
  /// POST-binding one, else the first.
  TomSamlEndpoint? get defaultAssertionConsumerService {
    for (final service in assertionConsumerServices) {
      if (service.isDefault) return service;
    }
    for (final service in assertionConsumerServices) {
      if (service.binding == TomSamlNames.postBinding) return service;
    }
    return assertionConsumerServices.firstOrNull;
  }

  @override
  String toString() => 'TomSamlServiceProvider($id, $entityId)';
}

/// The service providers registered with each tenant's identity provider.
abstract interface class TomSamlServiceProviderRegistry {
  /// The provider registered at [issuer] with [entityId], or `null`.
  Future<TomSamlServiceProvider?> byEntityId(
    TomOidcIssuer issuer,
    String entityId,
  );

  /// The provider registered at [issuer] under [id], or `null`.
  Future<TomSamlServiceProvider?> byId(TomOidcIssuer issuer, String id);

  /// Every provider registered at [issuer].
  Future<List<TomSamlServiceProvider>> providers(TomOidcIssuer issuer);

  /// Whether the application [applicationId] of [issuer] is enabled; a
  /// provider of a disabled application is refused like a disabled provider.
  Future<bool> applicationEnabled(TomOidcIssuer issuer, String applicationId);
}

/// The reference [TomSamlServiceProviderRegistry]: providers in memory, per
/// tenant (`null`: the deployment's issuer).
class TomMemorySamlServiceProviderRegistry
    implements TomSamlServiceProviderRegistry {
  final Map<String?, Map<String, TomSamlServiceProvider>> _byTenant = {};

  /// Registers [provider] for [tenant], replacing one of the same id.
  void register(TomSamlServiceProvider provider, {String? tenant}) =>
      (_byTenant[tenant] ??= {})[provider.id] = provider;

  /// Removes the provider [id] of [tenant].
  void remove(String id, {String? tenant}) => _byTenant[tenant]?.remove(id);

  final Set<(String?, String)> _disabledApplications = {};

  /// Disables the application [applicationId] of [tenant]: its providers are
  /// refused.
  void disableApplication(String applicationId, {String? tenant}) =>
      _disabledApplications.add((tenant, applicationId));

  /// Enables it again.
  void enableApplication(String applicationId, {String? tenant}) =>
      _disabledApplications.remove((tenant, applicationId));

  @override
  Future<bool> applicationEnabled(
    TomOidcIssuer issuer,
    String applicationId,
  ) async => !_disabledApplications.contains((issuer.tenant, applicationId));

  @override
  Future<TomSamlServiceProvider?> byEntityId(
    TomOidcIssuer issuer,
    String entityId,
  ) async {
    for (final provider in await providers(issuer)) {
      if (provider.entityId == entityId) return provider;
    }
    return null;
  }

  @override
  Future<TomSamlServiceProvider?> byId(TomOidcIssuer issuer, String id) async =>
      _byTenant[issuer.tenant]?[id];

  @override
  Future<List<TomSamlServiceProvider>> providers(TomOidcIssuer issuer) async =>
      List.unmodifiable(_byTenant[issuer.tenant]?.values ?? const []);
}

// ---------------------------------------------------------------------------
// Persistent NameIDs
// ---------------------------------------------------------------------------

/// The secret a tenant's persistent NameIDs are derived under: a persistent
/// NameID is an HMAC of the subject and the provider's entity id under it
/// ([TomSamlNameIds.persistent]), so it is stable per provider, differs
/// between providers and reveals nothing of the account. Changing a tenant's
/// secret changes every persistent NameID it issued.
abstract interface class TomSamlNameIdSecrets {
  /// [issuer]'s secret, at least 32 bytes.
  Future<List<int>> secretFor(TomOidcIssuer issuer);
}

/// The reference [TomSamlNameIdSecrets]: each tenant's secret derived from
/// one installation secret ([secret], at least 32 bytes) as HMAC-SHA256 of
/// the tenant id — keep the installation secret as a secret of the
/// deployment (`tom_core_secrets`).
class TomDerivedSamlNameIdSecrets implements TomSamlNameIdSecrets {
  /// Over the installation [secret].
  TomDerivedSamlNameIdSecrets(List<int> secret)
    : _secret = List.unmodifiable(secret) {
    if (secret.length < 32) {
      // throws-outside-family: programmer error — a secret too short to
      // derive NameIDs under.
      throw ArgumentError.value(
        secret.length,
        'secret',
        'is shorter than 32 bytes',
      );
    }
  }

  final List<int> _secret;

  @override
  Future<List<int>> secretFor(TomOidcIssuer issuer) async => crypto.Hmac(
    crypto.sha256,
    _secret,
  ).convert(utf8.encode('saml-name-id:${issuer.tenant ?? ''}')).bytes;
}

// ---------------------------------------------------------------------------
// The switch and the settings per tenant
// ---------------------------------------------------------------------------

/// Whether a tenant's SAML identity provider answers at all. Off, every
/// endpoint of the tenant answers `404`; the emergency switch turns it off
/// (BQ-524 (a)).
abstract interface class TomSamlIdentityProviderSwitch {
  /// Whether [issuer]'s identity provider is on.
  Future<bool> isEnabled(TomOidcIssuer issuer);
}

/// The reference [TomSamlIdentityProviderSwitch]: on for every tenant unless
/// [disable]d, or off for all with [enabled] `false`.
class TomStaticSamlIdentityProviderSwitch
    implements TomSamlIdentityProviderSwitch {
  /// On for every tenant but [disabledTenants].
  TomStaticSamlIdentityProviderSwitch({
    this.enabled = true,
    Set<String> disabledTenants = const {},
  }) : _disabled = {...disabledTenants};

  /// Off for every tenant when `false` — the emergency switch.
  bool enabled;

  final Set<String> _disabled;

  /// Turns [tenant]'s identity provider off.
  void disable(String tenant) => _disabled.add(tenant);

  /// Turns [tenant]'s identity provider on again.
  void enable(String tenant) => _disabled.remove(tenant);

  @override
  Future<bool> isEnabled(TomOidcIssuer issuer) async =>
      enabled && !_disabled.contains(issuer.tenant);
}

/// A tenant's settings of its identity provider.
abstract interface class TomSamlIdentityProviderSettings {
  /// Whether every request to [issuer] must be signed
  /// (`saml.requireSignedRequests`); the metadata says so
  /// (`WantAuthnRequestsSigned`). A provider may require it on its own too.
  Future<bool> requireSignedRequests(TomOidcIssuer issuer);

  /// How long an assertion of [issuer] is valid (`saml.assertionLifetime`).
  Future<Duration> assertionLifetime(TomOidcIssuer issuer);
}

/// The reference [TomSamlIdentityProviderSettings]: the same for every tenant
/// unless [perTenant] names one.
class TomStaticSamlIdentityProviderSettings
    implements TomSamlIdentityProviderSettings {
  /// Settings; the assertion lifetime is at most five minutes by default.
  const TomStaticSamlIdentityProviderSettings({
    this.signedRequests = false,
    this.lifetime = const Duration(minutes: 5),
    this.signedRequestsPerTenant = const {},
  });

  /// Whether requests must be signed.
  final bool signedRequests;

  /// The assertion lifetime.
  final Duration lifetime;

  /// Tenants whose setting differs from [signedRequests].
  final Map<String, bool> signedRequestsPerTenant;

  @override
  Future<bool> requireSignedRequests(TomOidcIssuer issuer) async =>
      signedRequestsPerTenant[issuer.tenant] ?? signedRequests;

  @override
  Future<Duration> assertionLifetime(TomOidcIssuer issuer) async => lifetime;
}

// ---------------------------------------------------------------------------
// Signing keys
// ---------------------------------------------------------------------------

/// One signing key of a tenant's identity provider, as its metadata publishes
/// it: [certificate] (base64 DER) and, for the one that signs, [isActive].
class TomSamlSigningCredential {
  /// A credential.
  const TomSamlSigningCredential({
    required this.keyId,
    required this.privateKey,
    required this.certificate,
    required this.isActive,
  });

  /// The key's id.
  final String keyId;

  /// What signs: an RSA key, or an EC key on P-256.
  final pc.PrivateKey privateKey;

  /// The certificate the metadata lists.
  final String certificate;

  /// Whether it is the key that signs now; the others are published only.
  final bool isActive;
}

/// The signing keys of each tenant's identity provider.
abstract interface class TomSamlIdentityProviderKeys {
  /// Every key [issuer]'s metadata publishes — next, active, retired within
  /// its window; never a compromised one.
  Future<List<TomSamlSigningCredential>> published(TomOidcIssuer issuer);
}

/// The reference [TomSamlIdentityProviderKeys]: the tenant's
/// identity-provider keys in its tenant key store ([TomSamlTenantKeys], the
/// given one or `TomSamlTenantKeys.current`), read in the tenant's context.
class TomTenantSamlIdentityProviderKeys implements TomSamlIdentityProviderKeys {
  /// Over [keys], or the installed ones.
  const TomTenantSamlIdentityProviderKeys([this.keys]);

  /// The tenant keys used; `null` reads `TomSamlTenantKeys.current`.
  final TomSamlTenantKeys? keys;

  @override
  Future<List<TomSamlSigningCredential>> published(TomOidcIssuer issuer) async {
    final keys = this.keys ?? TomSamlTenantKeys.current;
    if (keys == null) return const [];
    return [
      for (final pair in await keys.identityProviderKeys())
        TomSamlSigningCredential(
          keyId: pair.info.keyId,
          privateKey: pair.privateKey,
          certificate: pair.certificate,
          isActive: pair.info.state == TomTenantKeyState.active,
        ),
    ];
  }
}

/// A [TomSamlIdentityProviderKeys] with fixed keys per tenant, for tests and
/// samples.
class TomStaticSamlIdentityProviderKeys implements TomSamlIdentityProviderKeys {
  /// Keys per tenant (`null`: the deployment's issuer).
  TomStaticSamlIdentityProviderKeys(this.keys);

  /// The keys per tenant, changed freely by a test.
  final Map<String?, List<TomSamlSigningCredential>> keys;

  @override
  Future<List<TomSamlSigningCredential>> published(
    TomOidcIssuer issuer,
  ) async => List.unmodifiable(keys[issuer.tenant] ?? const []);
}

// ---------------------------------------------------------------------------
// Audit
// ---------------------------------------------------------------------------

/// One SAML event: [name] (`saml.signOn`, `saml.signOnRefused`,
/// `saml.logout`, `saml.logoutRefused`, `saml.metadata`), at [issuer], for
/// the provider [serviceProvider] (its entity id) and [subject], with its
/// [outcome], the [reason] key of a refusal, and [detail].
class TomSamlEvent {
  /// An event.
  TomSamlEvent({
    required this.name,
    required this.issuer,
    this.serviceProvider,
    this.subject,
    this.outcome = TomAuditOutcome.succeeded,
    this.reason,
    this.detail,
    DateTime? at,
  }) : at = at ?? tomNow();

  /// What happened.
  final String name;

  /// The issuer.
  final String issuer;

  /// The service provider's entity id, when known.
  final String? serviceProvider;

  /// The user, when known.
  final String? subject;

  /// Succeeded, failed or denied.
  final TomAuditOutcome outcome;

  /// The key a refusal was raised with.
  final String? reason;

  /// A short detail (never a secret, an assertion or a request).
  final String? detail;

  /// When.
  final DateTime at;
}

/// Where the identity provider's events go.
abstract interface class TomSamlAuditSink {
  /// Records [event].
  Future<void> record(TomSamlEvent event);
}

/// The reference [TomSamlAuditSink]: each event an entry of the audit trail
/// (`TomAuditTrail.recordAction`, action `execute`, target the event's name,
/// target key the service provider).
class TomAuditTrailSamlAuditSink implements TomSamlAuditSink {
  /// The sink.
  const TomAuditTrailSamlAuditSink();

  @override
  Future<void> record(TomSamlEvent event) => TomAuditTrail.recordAction(
    action: TomAuditAction.execute,
    target: event.name,
    targetKey: event.serviceProvider,
    outcome: event.outcome,
    detail: [
      'issuer ${event.issuer}',
      if (event.subject != null) 'subject ${event.subject}',
      if (event.reason != null) 'reason ${event.reason}',
      if (event.detail != null) event.detail!,
    ].join('; '),
  );
}

/// A [TomSamlAuditSink] keeping the events in [events], for tests.
class TomMemorySamlAuditSink implements TomSamlAuditSink {
  /// The events recorded, oldest first.
  final List<TomSamlEvent> events = [];

  @override
  Future<void> record(TomSamlEvent event) async => events.add(event);
}

// ---------------------------------------------------------------------------
// Rate-limit classes
// ---------------------------------------------------------------------------

/// The operation names the identity provider's endpoints count as.
abstract final class TomSamlOperations {
  /// The metadata.
  static const String metadata = 'samlMetadata';

  /// The single sign-on service, and the IdP-initiated start.
  static const String singleSignOn = 'samlSingleSignOn';

  /// The single logout service.
  static const String singleLogout = 'samlSingleLogout';

  /// Every operation.
  static const List<String> all = [metadata, singleSignOn, singleLogout];
}

/// The rate-limit class each endpoint of the identity provider counts in.
abstract interface class TomSamlRateLimitClasses {
  /// The class [operation] ([TomSamlOperations]) counts in, or `null` for
  /// none.
  String? classOf(String operation);
}

/// The reference [TomSamlRateLimitClasses]: single sign-on and single logout
/// in [authenticationClass], the metadata in none.
class TomDefaultSamlRateLimitClasses implements TomSamlRateLimitClasses {
  /// The classes.
  const TomDefaultSamlRateLimitClasses({
    this.authenticationClass = 'authentication',
  });

  /// The class of the sign-in side.
  final String authenticationClass;

  @override
  String? classOf(String operation) => switch (operation) {
    TomSamlOperations.singleSignOn ||
    TomSamlOperations.singleLogout => authenticationClass,
    _ => null,
  };

  /// The operations, in their classes, to register with the rate limits'
  /// operation registry (`TomRateLimitOperations.register`).
  List<TomRateLimitOperation> operations() => [
    for (final operation in TomSamlOperations.all)
      TomRateLimitOperation(operation, rateLimitClass: classOf(operation)),
  ];
}

// ---------------------------------------------------------------------------
// User authentication (the single sign-on service)
// ---------------------------------------------------------------------------

/// What a sign-on asks of the user's sign-in: for [serviceProvider] at
/// [issuer], over the browser's [request]; [forceAuthn] (a fresh sign-in),
/// [isPassive] (no interaction allowed), [requestedContexts] (the
/// authentication context classes asked for, in preference order).
class TomSamlAuthenticationRequest {
  /// A request.
  const TomSamlAuthenticationRequest({
    required this.issuer,
    required this.serviceProvider,
    required this.request,
    this.forceAuthn = false,
    this.isPassive = false,
    this.requestedContexts = const [],
  });

  /// The issuer asked.
  final TomOidcIssuer issuer;

  /// The provider the user signs on to.
  final TomSamlServiceProvider serviceProvider;

  /// The HTTP request (its cookies carry the user's session).
  final Request request;

  /// `ForceAuthn`: an existing session does not count.
  final bool forceAuthn;

  /// `IsPassive`: the user may not be asked anything.
  final bool isPassive;

  /// The `RequestedAuthnContext` classes.
  final List<String> requestedContexts;
}

/// Signs the user in for a sign-on, and says whether they may reach the
/// provider's application.
///
/// The outcomes are the authorization server's: signed in
/// ([TomOidcSignedIn]), a page first ([TomOidcInteractionRequired]), or
/// refused ([TomOidcInteractionRefused]).
abstract interface class TomSamlUserAuthentication {
  /// The user [request] is for, or what must happen first.
  Future<TomOidcInteraction> authenticate(TomSamlAuthenticationRequest request);

  /// Whether [user] has access to [serviceProvider]'s application; refused
  /// (`RequestDenied`) otherwise.
  Future<bool> mayAccess(
    TomOidcIssuer issuer,
    TomSamlServiceProvider serviceProvider,
    TomOidcAuthenticatedUser user,
  );

  /// The session [request]'s browser is signed in with at [issuer] (its
  /// cookies), or `null` for none — the session an IdP-initiated single
  /// logout from the application's sign-out page ends.
  Future<String?> currentSession(TomOidcIssuer issuer, Request request);
}

/// A reference [TomSamlUserAuthentication] that signs every request in as
/// [user], with access to the applications in [applications] (every one when
/// `null`) — for tests and samples without a sign-in page.
class TomFixedSamlUserAuthentication implements TomSamlUserAuthentication {
  /// Signs everyone in as [user].
  const TomFixedSamlUserAuthentication(this.user, {this.applications});

  /// The user.
  final TomOidcAuthenticatedUser user;

  /// The applications the user may reach, or `null` for every one.
  final Set<String>? applications;

  @override
  Future<TomOidcInteraction> authenticate(
    TomSamlAuthenticationRequest request,
  ) async => TomOidcSignedIn(user);

  @override
  Future<bool> mayAccess(
    TomOidcIssuer issuer,
    TomSamlServiceProvider serviceProvider,
    TomOidcAuthenticatedUser user,
  ) async => applications?.contains(serviceProvider.applicationId) ?? true;

  /// The [user]'s session, signed in or not.
  @override
  Future<String?> currentSession(TomOidcIssuer issuer, Request request) async =>
      user.sessionId;
}

/// The application's sign-in for a sign-on, as
/// [TomCallbackSamlUserAuthentication] calls it.
typedef TomSamlSignIn =
    Future<TomOidcInteraction> Function(TomSamlAuthenticationRequest request);

/// The application's access check for a sign-on, as
/// [TomCallbackSamlUserAuthentication] calls it.
typedef TomSamlAccessCheck =
    Future<bool> Function(
      TomOidcIssuer issuer,
      TomSamlServiceProvider serviceProvider,
      TomOidcAuthenticatedUser user,
    );

/// The application's lookup of the session a request's browser is signed
/// in with, as [TomCallbackSamlUserAuthentication] calls it.
typedef TomSamlCurrentSession =
    Future<String?> Function(TomOidcIssuer issuer, Request request);

/// A reference [TomSamlUserAuthentication] answering through the
/// application's own sign-in ([signIn]), access check ([access]) and
/// session lookup ([session]).
class TomCallbackSamlUserAuthentication implements TomSamlUserAuthentication {
  /// Asks [signIn], [access] and [session].
  const TomCallbackSamlUserAuthentication({
    required this.signIn,
    required this.access,
    this.session,
  });

  /// The application's sign-in.
  final TomSamlSignIn signIn;

  /// The application's access check.
  final TomSamlAccessCheck access;

  /// The application's session lookup; `null`: no browser is signed in
  /// (an IdP-initiated logout from the sign-out page then ends nothing).
  final TomSamlCurrentSession? session;

  @override
  Future<TomOidcInteraction> authenticate(
    TomSamlAuthenticationRequest request,
  ) => signIn(request);

  @override
  Future<bool> mayAccess(
    TomOidcIssuer issuer,
    TomSamlServiceProvider serviceProvider,
    TomOidcAuthenticatedUser user,
  ) => access(issuer, serviceProvider, user);

  @override
  Future<String?> currentSession(TomOidcIssuer issuer, Request request) async =>
      session == null ? null : await session!(issuer, request);
}

// ---------------------------------------------------------------------------
// Attributes
// ---------------------------------------------------------------------------

/// What an assertion says of its user: the [email] a `emailAddress` NameID
/// is (verified, or `null`), and the [claims] the provider's attribute
/// mapping picks from.
class TomSamlSubjectClaims {
  /// The user's claims.
  const TomSamlSubjectClaims({this.email, this.claims = const {}});

  /// The verified e-mail address, or `null`.
  final String? email;

  /// Claim name to value (a string, or a list of strings).
  final Map<String, Object?> claims;

  /// The SAML attributes [serviceProvider]'s attribute mapping names, each
  /// with its values; a claim the mapping does not name is never sent.
  Map<String, List<String>> attributesFor(
    TomSamlServiceProvider serviceProvider,
  ) => {
    for (final MapEntry(key: claim, value: attribute)
        in serviceProvider.attributeMapping.entries)
      if (claims[claim] case final value?)
        attribute: [
          if (value is Iterable) ...value.map((v) => '$v') else '$value',
        ],
  };
}

/// The claims of a signed-in user an assertion is built from.
abstract interface class TomSamlClaimsProvider {
  /// [user]'s claims for [serviceProvider] at [issuer].
  Future<TomSamlSubjectClaims> claimsFor(
    TomOidcIssuer issuer,
    TomSamlServiceProvider serviceProvider,
    TomOidcAuthenticatedUser user,
  );
}

/// The reference [TomSamlClaimsProvider]: each subject's claims from a map.
class TomMapSamlClaimsProvider implements TomSamlClaimsProvider {
  /// Claims per subject.
  const TomMapSamlClaimsProvider(this.subjects);

  /// Subject to claims.
  final Map<String, TomSamlSubjectClaims> subjects;

  @override
  Future<TomSamlSubjectClaims> claimsFor(
    TomOidcIssuer issuer,
    TomSamlServiceProvider serviceProvider,
    TomOidcAuthenticatedUser user,
  ) async => subjects[user.subject] ?? const TomSamlSubjectClaims();
}

// ---------------------------------------------------------------------------
// The sign-ons of a session (single logout)
// ---------------------------------------------------------------------------

/// One sign-on to a service provider within a user's session: what single
/// logout sends the provider its `LogoutRequest` about.
class TomSamlParticipant {
  /// A sign-on.
  const TomSamlParticipant({
    required this.sessionId,
    required this.serviceProvider,
    required this.nameId,
    required this.nameIdFormat,
    required this.sessionIndex,
    required this.subject,
  });

  /// The user's session.
  final String sessionId;

  /// The provider's registration id.
  final String serviceProvider;

  /// The NameID its assertion carried.
  final String nameId;

  /// The NameID's format.
  final TomSamlNameIdFormat nameIdFormat;

  /// The `SessionIndex` its assertion carried.
  final String sessionIndex;

  /// The user.
  final String subject;
}

/// The sign-ons each session holds, per tenant.
abstract interface class TomSamlParticipants {
  /// Records [participant], replacing an earlier sign-on of the same
  /// provider in the same session.
  Future<void> record(TomOidcIssuer issuer, TomSamlParticipant participant);

  /// The sign-ons of [sessionId] at [issuer].
  Future<List<TomSamlParticipant>> ofSession(
    TomOidcIssuer issuer,
    String sessionId,
  );

  /// The sign-ons to [serviceProvider] at [issuer] whose NameID is [nameId],
  /// in every session — what a provider's `LogoutRequest` names.
  Future<List<TomSamlParticipant>> byNameId(
    TomOidcIssuer issuer,
    String serviceProvider,
    String nameId,
  );

  /// Forgets [serviceProvider]'s sign-on in [sessionId] (every one when
  /// `null`).
  Future<void> remove(
    TomOidcIssuer issuer,
    String sessionId, {
    String? serviceProvider,
  });
}

/// The reference [TomSamlParticipants], in one process's memory.
class TomMemorySamlParticipants implements TomSamlParticipants {
  final Map<(String?, String), Map<String, TomSamlParticipant>> _sessions = {};

  @override
  Future<void> record(
    TomOidcIssuer issuer,
    TomSamlParticipant participant,
  ) async =>
      (_sessions[(issuer.tenant, participant.sessionId)] ??=
              {})[participant.serviceProvider] =
          participant;

  @override
  Future<List<TomSamlParticipant>> ofSession(
    TomOidcIssuer issuer,
    String sessionId,
  ) async => List.unmodifiable(
    _sessions[(issuer.tenant, sessionId)]?.values ?? const [],
  );

  @override
  Future<List<TomSamlParticipant>> byNameId(
    TomOidcIssuer issuer,
    String serviceProvider,
    String nameId,
  ) async => [
    for (final MapEntry(key: (tenant, _), value: signOns) in _sessions.entries)
      if (tenant == issuer.tenant)
        if (signOns[serviceProvider] case final signOn?
            when signOn.nameId == nameId)
          signOn,
  ];

  @override
  Future<void> remove(
    TomOidcIssuer issuer,
    String sessionId, {
    String? serviceProvider,
  }) async {
    final key = (issuer.tenant, sessionId);
    if (serviceProvider == null) {
      _sessions.remove(key);
      return;
    }
    _sessions[key]?.remove(serviceProvider);
    if (_sessions[key]?.isEmpty ?? false) _sessions.remove(key);
  }
}
