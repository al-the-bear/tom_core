/// Who calls the SCIM endpoints: the authenticators that admit a SCIM client,
/// and the actor a request then runs as.
///
/// A SCIM client authenticates with a bearer token. Two kinds are accepted, in
/// the order the installed [TomScimAuthenticator]s are tried:
///
/// | Authenticator | Token | Actor |
/// | ------------- | ----- | ----- |
/// | [TomScimSecretAuthenticator] | a static secret configured for the deployment or the tenant (`scim.bearerTokens`, `scim.tenants.<id>.bearerTokens`) | `scim` (or `scim:<tenant>`), no principal |
/// | [TomScimServiceAccountAuthenticator] | an OAuth access token this server issued to a service account (client credentials), holding the provisioning right | the service account's principal |
///
/// The admitted [TomScimActor] is in the zone for the rest of the request
/// ([TomScimActor.current]); a service account's principal is installed as the
/// zone's `TomPrincipal` too, so rights checks and the audit trail see the
/// service account, not an anonymous caller.
library;

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'jwt_signing.dart';
import 'scim_resource.dart';

/// The caller a SCIM request runs as.
class TomScimActor {
  /// An actor named [username], authenticated by [kind], with [principal]
  /// when it is a principal of this server.
  const TomScimActor({
    required this.username,
    required this.kind,
    this.principal,
  });

  /// The name the audit trail records — `scim`, `scim:<tenant>`, or the
  /// service account's username.
  final String username;

  /// How the caller authenticated: `secret` or `serviceAccount`.
  final String kind;

  /// The service account's principal, or `null` for a static secret.
  final TomPrincipal? principal;

  /// The actor of the SCIM request in progress, or `null` outside one.
  static TomScimActor? get current =>
      Zone.current[TomScimActor] as TomScimActor?;

  /// Runs [body] as this actor: [current] answers it, and a service account's
  /// [principal] is the zone's `TomPrincipal`.
  Future<T> run<T>(Future<T> Function() body) => runZoned(
    body,
    zoneValues: {TomScimActor: this, TomPrincipal: ?principal},
  );

  @override
  String toString() => 'TomScimActor($kind $username)';
}

/// Admits a SCIM client by the `Authorization` header it sent.
abstract interface class TomScimAuthenticator {
  /// The actor [authorizationHeader] (the raw header, or `null`) admits in the
  /// tenant in context, or `null` when this authenticator does not admit it.
  ///
  /// Throws a `TomScimException` (`scim.forbidden`) for a caller it
  /// recognises but refuses — a service account without the provisioning
  /// right.
  Future<TomScimActor?> authenticate(String? authorizationHeader);
}

/// The bearer token of an `Authorization` header, or `null`.
String? tomScimBearerOf(String? header) {
  if (header == null) return null;
  final space = header.indexOf(' ');
  if (space < 0 || header.substring(0, space).toLowerCase() != 'bearer') {
    return null;
  }
  final token = header.substring(space + 1).trim();
  return token.isEmpty ? null : token;
}

/// Admits a static secret: one of the deployment's [bearerTokens] outside every
/// tenant, one of a tenant's [tenantBearerTokens] inside that tenant.
///
/// The secrets are held as SHA-256 digests and compared in constant time.
class TomScimSecretAuthenticator implements TomScimAuthenticator {
  /// Creates the authenticator over the configured secrets.
  TomScimSecretAuthenticator({
    List<String> bearerTokens = const [],
    Map<String, List<String>> tenantBearerTokens = const {},
  }) : _digests = _digestsOf(bearerTokens),
       _tenantDigests = {
         for (final entry in tenantBearerTokens.entries)
           entry.key: _digestsOf(entry.value),
       };

  final List<List<int>> _digests;

  final Map<String, List<List<int>>> _tenantDigests;

  /// Whether any secret is configured.
  bool get isEmpty =>
      _digests.isEmpty && _tenantDigests.values.every((d) => d.isEmpty);

  /// The tenants that have secrets of their own.
  Set<String> get tenants => {
    for (final entry in _tenantDigests.entries)
      if (entry.value.isNotEmpty) entry.key,
  };

  static List<List<int>> _digestsOf(List<String> tokens) => [
    for (final token in tokens)
      if (token.isNotEmpty) _digest(token),
  ];

  static List<int> _digest(String token) =>
      crypto.sha256.convert(utf8.encode(token)).bytes;

  /// Whether [header] carries a secret of the tenant in context — or,
  /// outside every tenant, of the deployment.
  bool admits(String? header) {
    final bearer = tomScimBearerOf(header);
    if (bearer == null) return false;
    final tenant = TomTenantContext.currentId;
    final digests = tenant == null
        ? _digests
        : (_tenantDigests[tenant] ?? const <List<int>>[]);
    final presented = _digest(bearer);
    var admitted = false;
    for (final digest in digests) {
      var difference = 0;
      for (var i = 0; i < digest.length; i++) {
        difference |= digest[i] ^ presented[i];
      }
      admitted |= difference == 0;
    }
    return admitted;
  }

  @override
  Future<TomScimActor?> authenticate(String? authorizationHeader) async {
    if (!admits(authorizationHeader)) return null;
    final tenant = TomTenantContext.currentId;
    return TomScimActor(
      username: tenant == null ? 'scim' : 'scim:$tenant',
      kind: 'secret',
    );
  }
}

/// Admits an OAuth access token this server issued to a service account
/// (the client-credentials grant), when the service account holds the
/// provisioning right.
///
/// The token is verified as every bearer token of this server is
/// (`verifyBearerToken`: signature, issuer and audience of its tenant,
/// lifetime) and turned into the service account's principal. In a tenant the
/// principal must be of that tenant. [mayProvision] decides the right; the
/// [TomScimServiceAccountAuthenticator.withRole] form asks for a role.
class TomScimServiceAccountAuthenticator implements TomScimAuthenticator {
  /// Creates the authenticator; [mayProvision] answers whether a verified
  /// principal may provision.
  TomScimServiceAccountAuthenticator({
    required this.mayProvision,
    TomPrincipal Function(TomClientJwtToken token)? principalOf,
  }) : _principalOf =
           principalOf ??
           TomBearerAuthentication.convertTokenPayloadToPrincipal;

  /// A service account may provision when it holds [role].
  factory TomScimServiceAccountAuthenticator.withRole(String role) =>
      TomScimServiceAccountAuthenticator(
        mayProvision: (principal) => principal.aci.roles.contains(role),
      );

  /// Whether a verified service account may provision.
  final bool Function(TomPrincipal principal) mayProvision;

  final TomPrincipal Function(TomClientJwtToken token) _principalOf;

  @override
  Future<TomScimActor?> authenticate(String? authorizationHeader) async {
    final bearer = tomScimBearerOf(authorizationHeader);
    // A static secret is no JWT; leave it to the secret authenticator
    // without logging a refused signature for it.
    if (bearer == null || bearer.split('.').length != 3) return null;
    final token = verifyBearerToken(bearer);
    if (token == null) return null;
    final TomPrincipal principal;
    try {
      principal = _principalOf(token);
    } on Object {
      return null;
    }
    final tenant = TomTenantContext.currentId;
    if (tenant != null && principal.tenant != tenant) return null;
    if (!mayProvision(principal)) {
      throw TomScimException(
        'scim.forbidden',
        'The service account "${principal.username}" may not provision by '
            'SCIM.',
        status: 403,
      );
    }
    return TomScimActor(
      username: principal.username,
      kind: 'serviceAccount',
      principal: principal,
    );
  }
}
