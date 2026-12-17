// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Google identity tokens, verified: what a Compute Engine instance, a GKE
/// workload (workload identity) or a Cloud Run service proves it runs as.
///
/// The workload fetches the token from its metadata server for an audience
/// of the verifier's choosing —
/// `/computeMetadata/v1/instance/service-accounts/default/identity?audience=<aud>&format=full`
/// (`format=full` adds the `google.compute_engine` claims of an instance) —
/// and sends it; [TomGcpIdentityTokenVerifier] checks it against Google's key
/// set.
library;

import 'package:http/http.dart' as http;

import 'identity_token.dart';
import 'workload_identity.dart';

/// Verifies Google identity tokens.
///
/// The [TomWorkloadIdentity] it answers:
///
/// - `account` — the project id: the `google.compute_engine.project_id`
///   claim, else the project of a user-managed service account's e-mail
///   (`<name>@<project>.iam.gserviceaccount.com`), else the
///   `google.compute_engine.project_number`, else `""`;
/// - `principal` — the service account's e-mail, else the token's subject;
/// - attributes `email`, `subject`, `authorizedParty` and, from an instance's
///   token, `projectNumber`, `zone`, `instanceId`, `instanceName`.
class TomGcpIdentityTokenVerifier extends TomWorkloadIdentityVerifier {
  /// A verifier of tokens for one of [audiences]. [projects], when not
  /// empty, are the only accepted projects (reason `account`);
  /// [requireInstance] refuses a token without the `google.compute_engine`
  /// claims (reason `instance`). [keys] defaults to Google's key set at
  /// [googleKeySet].
  TomGcpIdentityTokenVerifier({
    required Set<String> audiences,
    this.projects = const {},
    this.requireInstance = false,
    TomJsonWebKeySet? keys,
    http.Client? httpClient,
    Duration skew = const Duration(seconds: 60),
    DateTime Function()? clock,
  }) : check = TomIdentityTokenCheck(
         platform: TomWorkloadPlatform.gcp,
         keys:
             keys ??
             TomJsonWebKeySet(
               googleKeySet,
               httpClient: httpClient,
               clock: clock,
             ),
         issuers: issuers,
         audiences: audiences,
         skew: skew,
         clock: clock,
       );

  /// Google's signing keys of identity tokens.
  static final Uri googleKeySet = Uri.parse(
    'https://www.googleapis.com/oauth2/v3/certs',
  );

  /// The issuers of Google identity tokens.
  static const Set<String> issuers = {
    'https://accounts.google.com',
    'accounts.google.com',
  };

  /// The token checks.
  final TomIdentityTokenCheck check;

  /// The accepted projects; empty accepts any.
  final Set<String> projects;

  /// Whether only an instance's token is accepted.
  final bool requireInstance;

  @override
  String get platform => TomWorkloadPlatform.gcp;

  @override
  Future<TomWorkloadIdentity> verify(String proof) async {
    final claims = await check.verify(proof);
    final email = tomClaimAt(claims, ['email']);
    if (email != null && tomClaimAt(claims, ['email_verified']) == 'false') {
      throw TomWorkloadIdentityException.refused(
        platform,
        'email',
        'The token\'s e-mail $email is not verified.',
      );
    }
    final instance = {
      'projectNumber': ?tomClaimAt(claims, [
        'google',
        'compute_engine',
        'project_number',
      ]),
      'zone': ?tomClaimAt(claims, ['google', 'compute_engine', 'zone']),
      'instanceId': ?tomClaimAt(claims, [
        'google',
        'compute_engine',
        'instance_id',
      ]),
      'instanceName': ?tomClaimAt(claims, [
        'google',
        'compute_engine',
        'instance_name',
      ]),
    };
    if (requireInstance && instance['instanceId'] == null) {
      throw TomWorkloadIdentityException.refused(
        platform,
        'instance',
        'The token carries no Compute Engine instance.',
      );
    }
    final project =
        tomClaimAt(claims, ['google', 'compute_engine', 'project_id']) ??
        projectOfServiceAccount(email) ??
        instance['projectNumber'] ??
        '';
    if (projects.isNotEmpty && !projects.contains(project)) {
      throw TomWorkloadIdentityException.refused(
        platform,
        'account',
        'The project $project is not accepted.',
      );
    }
    final subject = tomClaimAt(claims, ['sub']) ?? '';
    return TomWorkloadIdentity(
      platform: platform,
      account: project,
      principal: email ?? subject,
      expiresAt: TomIdentityTokenCheck.expiryOf(claims),
      attributes: {
        'email': ?email,
        'subject': subject,
        'authorizedParty': ?tomClaimAt(claims, ['azp']),
        ...instance,
      },
    );
  }

  /// The project of a user-managed service account's [email]
  /// (`<name>@<project>.iam.gserviceaccount.com`), or `null`.
  static String? projectOfServiceAccount(String? email) {
    const suffix = '.iam.gserviceaccount.com';
    if (email == null || !email.endsWith(suffix)) return null;
    final at = email.indexOf('@');
    if (at < 0) return null;
    return email.substring(at + 1, email.length - suffix.length);
  }
}
