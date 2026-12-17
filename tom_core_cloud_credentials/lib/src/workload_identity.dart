// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Workload identity, the verifying side: what another party proves about
/// the cloud identity it runs as, and the common result every platform's
/// verifier answers.
///
/// The obtaining side — this machine's own credentials — is the rest of the
/// package (`TomAwsRoleCredentials`, `TomGoogleMetadataCredential`). A
/// verifier checks someone else's proof: an AWS caller's signed
/// `sts:GetCallerIdentity` request or its instance identity document, a
/// Google or Azure identity token, a Kubernetes service-account token. Each
/// answers a [TomWorkloadIdentity] or throws a
/// [TomWorkloadIdentityException].
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'cloud_credential_exception.dart';

/// The platforms a [TomWorkloadIdentity] comes from.
abstract final class TomWorkloadPlatform {
  /// Amazon Web Services: an IAM principal or an EC2 instance.
  static const String aws = 'aws';

  /// Google Cloud: a service account or a Compute Engine instance.
  static const String gcp = 'gcp';

  /// Microsoft Azure: a managed identity (or another Entra ID principal).
  static const String azure = 'azure';

  /// Kubernetes: a service account of a namespace.
  static const String kubernetes = 'kubernetes';
}

/// A workload's identity as a verifier established it.
///
/// - [platform] — one of [TomWorkloadPlatform];
/// - [account] — the boundary the platform scopes principals by: the AWS
///   account id, the Google project id, the Azure tenant id, the Kubernetes
///   namespace;
/// - [principal] — who it is inside that boundary: the IAM ARN, the service
///   account's e-mail (or the token's subject), the managed identity's object
///   id, `system:serviceaccount:<namespace>:<name>`;
/// - [attributes] — what else the proof says (the instance id, the region,
///   the pod), each platform's keys documented on its verifier;
/// - [expiresAt] — until when the verification counts: the token's expiry,
///   or the end of a signed request's acceptance window;
/// - [singleUse] — the proof is spent by its verification (a signed request
///   under a replay guard), so a verified proof must never be taken from a
///   cache in place of verifying it again.
class TomWorkloadIdentity {
  /// An identity as verified.
  const TomWorkloadIdentity({
    required this.platform,
    required this.account,
    required this.principal,
    required this.expiresAt,
    this.attributes = const {},
    this.singleUse = false,
  });

  /// The platform, one of [TomWorkloadPlatform].
  final String platform;

  /// The account, project, tenant or namespace.
  final String account;

  /// The principal inside [account].
  final String principal;

  /// What else the proof says.
  final Map<String, String> attributes;

  /// Until when the verification counts.
  final DateTime expiresAt;

  /// Whether the proof is spent by its verification.
  final bool singleUse;

  /// `<platform>:<account>:<principal>`, the identity as one text.
  String get key => '$platform:$account:$principal';

  /// As JSON.
  Map<String, Object?> toJson() => {
    'platform': platform,
    'account': account,
    'principal': principal,
    'attributes': attributes,
    'expiresAt': expiresAt.toUtc().toIso8601String(),
    'singleUse': singleUse,
  };

  @override
  String toString() => 'TomWorkloadIdentity($key)';
}

/// Verifies one platform's proofs of workload identity.
abstract class TomWorkloadIdentityVerifier {
  /// Const constructor for implementations.
  const TomWorkloadIdentityVerifier();

  /// The platform whose proofs this verifies, one of [TomWorkloadPlatform].
  String get platform;

  /// The identity [proof] establishes.
  ///
  /// Throws [TomWorkloadIdentityException]: permanent when the proof is
  /// refused (`isTransient` false), transient when the platform's endpoint
  /// that would decide cannot be reached.
  Future<TomWorkloadIdentity> verify(String proof);
}

/// A proof of workload identity was refused, or could not be checked.
///
/// Error keys (each verifier names the reasons it refuses with in
/// `parameters['reason']`):
///
/// - `cloud_credentials.workload_identity.malformed` — the proof cannot be
///   read; permanent.
/// - `cloud_credentials.workload_identity.refused` — the proof reads but does
///   not establish an acceptable identity (a bad signature, another audience,
///   issuer, account or namespace, expired, replayed); permanent.
/// - `cloud_credentials.workload_identity.unavailable` — the endpoint that
///   decides (STS, a key set, the TokenReview API) cannot be reached or
///   answered with a transient status; transient.
class TomWorkloadIdentityException extends TomCloudCredentialException {
  /// Creates the exception under [key].
  TomWorkloadIdentityException(
    super.key,
    super.defaultUserMessage, {
    required super.isTransient,
    super.statusCode,
    super.parameters,
    super.rootException,
  });

  /// A refusal: [reason] (a short code, e.g. `audience`) and [message].
  factory TomWorkloadIdentityException.refused(
    String platform,
    String reason,
    String message,
  ) => TomWorkloadIdentityException(
    'cloud_credentials.workload_identity.refused',
    message,
    isTransient: false,
    parameters: {'platform': platform, 'reason': reason},
  );

  /// A proof that cannot be read.
  factory TomWorkloadIdentityException.malformed(
    String platform,
    String message, {
    Object? rootException,
  }) => TomWorkloadIdentityException(
    'cloud_credentials.workload_identity.malformed',
    message,
    isTransient: false,
    parameters: {'platform': platform, 'reason': 'malformed'},
    rootException: rootException,
  );

  /// The deciding endpoint could not be reached or answered [statusCode].
  factory TomWorkloadIdentityException.unavailable(
    String platform,
    String message, {
    int? statusCode,
    Object? rootException,
  }) => TomWorkloadIdentityException(
    'cloud_credentials.workload_identity.unavailable',
    message,
    isTransient: true,
    statusCode: statusCode,
    parameters: {'platform': platform, 'reason': 'unavailable'},
    rootException: rootException,
  );

  /// The reason code, e.g. `audience`, `expired`, `replayed`.
  String get reason => '${parameters?['reason'] ?? ''}';
}

/// Remembers the single-use proofs already accepted, so a replayed one is
/// refused.
///
/// The default is per process ([TomMemoryWorkloadReplayGuard]); a cluster
/// installs a shared implementation so a proof spent on one node is refused
/// on every other.
abstract class TomWorkloadReplayGuard {
  /// Records [proofId] as spent until [notAfter] and answers whether it was
  /// new. One call, so two verifications racing on one proof cannot both be
  /// told they are first.
  Future<bool> claim(String proofId, DateTime notAfter);
}

/// A [TomWorkloadReplayGuard] in this process's memory.
class TomMemoryWorkloadReplayGuard implements TomWorkloadReplayGuard {
  /// A guard reading the time from [clock] (default `tomNow`).
  TomMemoryWorkloadReplayGuard({DateTime Function()? clock})
    : _clock = clock ?? tomNow;

  final DateTime Function() _clock;
  final Map<String, DateTime> _spent = {};

  @override
  Future<bool> claim(String proofId, DateTime notAfter) async {
    final now = _clock();
    _spent.removeWhere((_, until) => !now.isBefore(until));
    if (_spent.containsKey(proofId)) return false;
    _spent[proofId] = notAfter;
    return true;
  }

  /// How many spent proofs are remembered.
  int get size => _spent.length;
}
