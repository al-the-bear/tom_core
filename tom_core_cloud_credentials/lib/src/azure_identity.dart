// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Azure managed-identity tokens, verified: what a virtual machine, an App
/// Service, a Container App or an AKS workload proves it runs as.
///
/// The workload asks its managed-identity endpoint (IMDS,
/// `/metadata/identity/oauth2/token?resource=<the verifier's application id
/// URI>`) for an Entra ID access token whose audience is the verifier, and
/// sends it; [TomAzureManagedIdentityVerifier] checks it against the tenant's
/// OpenID keys.
library;

import 'package:http/http.dart' as http;

import 'identity_token.dart';
import 'workload_identity.dart';

/// Verifies Entra ID tokens of managed identities.
///
/// The [TomWorkloadIdentity] it answers:
///
/// - `account` — the tenant id (`tid`);
/// - `principal` — the identity's object id (`oid`);
/// - attributes `subject`, `appId` (`appid` or `azp`), `resourceId`
///   (`xms_mirid`, the managed identity's or its resource's id) and, read
///   from it, `subscription`, `resourceGroup`, `resourceName`.
class TomAzureManagedIdentityVerifier extends TomWorkloadIdentityVerifier {
  /// A verifier of tokens of [tenants] for one of [audiences] (the
  /// verifier's application id URI or client id). Both token versions'
  /// issuers of each tenant are accepted. [requireManagedIdentity] refuses a
  /// token without `xms_mirid` — an application's or a person's, not a
  /// managed identity's (reason `not_managed_identity`). [keys] defaults to
  /// Entra ID's key set at [entraKeySet].
  TomAzureManagedIdentityVerifier({
    required Set<String> tenants,
    required Set<String> audiences,
    this.requireManagedIdentity = true,
    TomJsonWebKeySet? keys,
    http.Client? httpClient,
    Duration skew = const Duration(seconds: 60),
    DateTime Function()? clock,
  }) : tenants = Set.unmodifiable(tenants),
       check = TomIdentityTokenCheck(
         platform: TomWorkloadPlatform.azure,
         keys:
             keys ??
             TomJsonWebKeySet(
               entraKeySet,
               httpClient: httpClient,
               clock: clock,
             ),
         issuers: {for (final t in tenants) ...issuersOf(t)},
         audiences: audiences,
         skew: skew,
         clock: clock,
       );

  /// Entra ID's signing keys, shared by every tenant.
  static final Uri entraKeySet = Uri.parse(
    'https://login.microsoftonline.com/common/discovery/v2.0/keys',
  );

  /// The issuers of [tenant]'s tokens, version 1 and version 2.
  static Set<String> issuersOf(String tenant) => {
    'https://sts.windows.net/$tenant/',
    'https://login.microsoftonline.com/$tenant/v2.0',
  };

  /// The accepted tenants.
  final Set<String> tenants;

  /// The token checks.
  final TomIdentityTokenCheck check;

  /// Whether only a managed identity's token is accepted.
  final bool requireManagedIdentity;

  @override
  String get platform => TomWorkloadPlatform.azure;

  @override
  Future<TomWorkloadIdentity> verify(String proof) async {
    final claims = await check.verify(proof);
    final tenant = tomClaimAt(claims, ['tid']);
    if (tenant == null || !tenants.contains(tenant)) {
      throw TomWorkloadIdentityException.refused(
        platform,
        'account',
        'The tenant $tenant is not accepted.',
      );
    }
    final objectId = tomClaimAt(claims, ['oid']);
    if (objectId == null) {
      throw TomWorkloadIdentityException.refused(
        platform,
        'principal',
        'The token names no object id.',
      );
    }
    final resourceId = tomClaimAt(claims, ['xms_mirid']);
    if (requireManagedIdentity && resourceId == null) {
      throw TomWorkloadIdentityException.refused(
        platform,
        'not_managed_identity',
        'The token is no managed identity\'s.',
      );
    }
    return TomWorkloadIdentity(
      platform: platform,
      account: tenant,
      principal: objectId,
      expiresAt: TomIdentityTokenCheck.expiryOf(claims),
      attributes: {
        'subject': ?tomClaimAt(claims, ['sub']),
        'appId':
            ?(tomClaimAt(claims, ['appid']) ?? tomClaimAt(claims, ['azp'])),
        'resourceId': ?resourceId,
        ...resourceParts(resourceId),
      },
    );
  }

  /// The `subscription`, `resourceGroup` and `resourceName` of an Azure
  /// resource id (`/subscriptions/<s>/resourcegroups/<g>/providers/.../<n>`).
  static Map<String, String> resourceParts(String? resourceId) {
    if (resourceId == null) return const {};
    final parts = resourceId.split('/').where((p) => p.isNotEmpty).toList();
    final result = <String, String>{};
    for (var i = 0; i + 1 < parts.length; i++) {
      switch (parts[i].toLowerCase()) {
        case 'subscriptions':
          result['subscription'] = parts[i + 1];
        case 'resourcegroups':
          result['resourceGroup'] = parts[i + 1];
      }
    }
    if (parts.length > 2) result['resourceName'] = parts.last;
    return result;
  }
}
