/// Sign-in by workload identity: a machine or a service proves the cloud
/// identity it runs as — an AWS IAM principal or EC2 instance, a Google
/// service account, an Azure managed identity, a Kubernetes service account
/// — and is admitted as the principal the application's policy maps that
/// identity to. No password and no key handed out: the platform vouches.
///
/// The proofs are checked by `tom_core_cloud_credentials`' verifiers
/// (`TomWorkloadIdentityVerifier`, one per platform); this module turns a
/// verified `TomWorkloadIdentity` into a principal.
///
/// ## Pieces
///
/// - [TomWorkloadIdentityPolicy] — the application's decision: which
///   identities are admitted, as which principal, in which tenant.
///   [TomWorkloadIdentityRules] is a policy of rules (platform, account and
///   principal patterns, attributes) for most deployments.
/// - [TomWorkloadIdentityAuthentication] — the provider: verifies a
///   [TomWorkloadIdentityCredential] with the verifier of its platform, asks
///   the policy, and caches the result until the identity's verification
///   lapses (never a single-use proof's, which is verified each time). It is
///   also a [TomRequestAuthenticator]: installed with
///   `TomRequestAuthenticators.install`, a request carrying
///   `Authorization: Workload <platform> <proof>` runs as the admitted
///   principal.
/// - [TomWorkloadIdentityAuthenticationService] — the same as a login: a
///   workload signs in through
///   `TomAuthenticationServer.authenticateWorkloadIdentity` and receives the
///   deployment's tokens, its tenant as their `tenant` claim.
library;

import 'dart:collection';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart';
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../little_things/server_exception.dart';
import 'authentication_server.dart';
import 'request_authenticators.dart';

// =============================================================================
// THE CREDENTIAL
// =============================================================================

/// A workload's proof of identity: its [platform] (a
/// `TomWorkloadPlatform` name, or the name a verifier was registered under)
/// and the [proof] text that platform's verifier reads.
class TomWorkloadIdentityCredential {
  /// The proof [proof] of [platform].
  const TomWorkloadIdentityCredential({
    required this.platform,
    required this.proof,
  });

  /// The platform the proof is for.
  final String platform;

  /// The proof.
  final String proof;

  /// The form a login carries it in (`TomAuthenticationMessage.password`):
  /// JSON `{"platform", "proof"}`.
  String toSubmission() => jsonEncode({'platform': platform, 'proof': proof});

  /// The credential in [submission], or `null` when it is none.
  static TomWorkloadIdentityCredential? fromSubmission(String? submission) {
    if (submission == null || submission.isEmpty) return null;
    try {
      final json = jsonDecode(submission);
      if (json is Map &&
          json['platform'] is String &&
          json['proof'] is String &&
          (json['platform'] as String).isNotEmpty &&
          (json['proof'] as String).isNotEmpty) {
        return TomWorkloadIdentityCredential(
          platform: json['platform'] as String,
          proof: json['proof'] as String,
        );
      }
    } on FormatException {
      // Not a credential.
    }
    return null;
  }

  @override
  String toString() => 'TomWorkloadIdentityCredential($platform)';
}

// =============================================================================
// THE POLICY
// =============================================================================

/// An identity admitted: the [principal] it runs as (authenticated, with its
/// roles), its access-control definition [acd] and its [tenant].
class TomWorkloadAdmission {
  /// An admission as [principal] with [acd] in [tenant] (`null` outside
  /// tenancy, or when the principal names its tenant itself).
  TomWorkloadAdmission({
    required this.principal,
    TomAccessControlDefinition? acd,
    this.tenant,
  }) : acd = acd ?? TomAccessControlDefinition();

  /// The principal the workload runs as.
  final TomPrincipal principal;

  /// The principal's access-control definition.
  final TomAccessControlDefinition acd;

  /// The tenant the principal belongs to.
  final String? tenant;

  /// [principal] with [tenant] set when it names none.
  TomPrincipal get tenantedPrincipal {
    if (tenant != null) principal.tenant ??= tenant;
    return principal;
  }
}

/// The application's decision: which verified workload identities are
/// admitted, and as whom.
abstract class TomWorkloadIdentityPolicy {
  /// Const constructor for implementations.
  const TomWorkloadIdentityPolicy();

  /// The admission of [identity], or `null` when it is not admitted.
  Future<TomWorkloadAdmission?> admit(TomWorkloadIdentity identity);
}

/// One rule of a [TomWorkloadIdentityRules] policy: identities of
/// [platform] whose account, principal and [attributes] match are admitted
/// as [username] with [roles] in [tenant].
///
/// A pattern is `*` (anything), a text ending in `*` (that prefix), or the
/// exact text. [username] may name `{account}`, `{principal}` and
/// `{attribute:<name>}` of the identity; by default it is the identity's
/// key, `<platform>:<account>:<principal>`.
class TomWorkloadIdentityRule {
  /// A rule.
  const TomWorkloadIdentityRule({
    required this.platform,
    this.account = '*',
    this.principal = '*',
    this.attributes = const {},
    this.username,
    this.roles = const [],
    this.tenant,
  });

  /// The platform.
  final String platform;

  /// The account pattern.
  final String account;

  /// The principal pattern.
  final String principal;

  /// Attribute name → pattern; each must match.
  final Map<String, String> attributes;

  /// The username template, or `null` for the identity's key.
  final String? username;

  /// The roles the principal holds.
  final List<String> roles;

  /// The tenant.
  final String? tenant;

  /// Whether [identity] matches.
  bool matches(TomWorkloadIdentity identity) =>
      identity.platform == platform &&
      _matches(account, identity.account) &&
      _matches(principal, identity.principal) &&
      attributes.entries.every(
        (e) =>
            identity.attributes[e.key] != null &&
            _matches(e.value, identity.attributes[e.key]!),
      );

  /// The username [identity] is admitted as.
  String usernameOf(TomWorkloadIdentity identity) {
    final template = username;
    if (template == null) return identity.key;
    return template
        .replaceAll('{account}', identity.account)
        .replaceAll('{principal}', identity.principal)
        .replaceAllMapped(
          RegExp(r'\{attribute:([^}]+)\}'),
          (m) => identity.attributes[m.group(1)] ?? '',
        );
  }

  static bool _matches(String pattern, String value) {
    if (pattern == '*') return true;
    if (pattern.endsWith('*')) {
      return value.startsWith(pattern.substring(0, pattern.length - 1));
    }
    return pattern == value;
  }
}

/// A [TomWorkloadIdentityPolicy] of [rules]: the first that matches admits.
class TomWorkloadIdentityRules extends TomWorkloadIdentityPolicy {
  /// The policy of [rules], asked in order.
  const TomWorkloadIdentityRules(this.rules);

  /// The rules.
  final List<TomWorkloadIdentityRule> rules;

  @override
  Future<TomWorkloadAdmission?> admit(TomWorkloadIdentity identity) async {
    for (final rule in rules) {
      if (!rule.matches(identity)) continue;
      final username = rule.usernameOf(identity);
      return TomWorkloadAdmission(
        principal: TomPrincipal(
          authenticated: true,
          user: TomUser(
            id: username,
            username: username,
            attributes: {
              'workloadPlatform': identity.platform,
              'workloadAccount': identity.account,
              'workloadPrincipal': identity.principal,
            },
          ),
          aci: TomAccessControlInformation(roles: rule.roles),
        ),
        tenant: rule.tenant,
      );
    }
    return null;
  }
}

// =============================================================================
// THE PROVIDER
// =============================================================================

/// A workload admitted: the [identity] verified and its [admission].
class TomWorkloadAdmitted {
  /// [identity] admitted as [admission].
  const TomWorkloadAdmitted(this.identity, this.admission);

  /// The verified identity.
  final TomWorkloadIdentity identity;

  /// What the policy admitted it as.
  final TomWorkloadAdmission admission;
}

/// The workload-identity provider: [verifiers] by platform and the
/// application's [policy].
///
/// Results are cached by the proof (its SHA-256) until the identity's
/// verification lapses, at most [maxCacheFor], for at most [maxCacheEntries]
/// proofs, so a workload presenting the same token on every request is
/// verified once. A single-use proof (`TomWorkloadIdentity.singleUse`, the
/// AWS signed request) is never cached: its verifier refuses it the second
/// time.
///
/// Refusals are `TomLoginException`s: `login.error.workload-identity.invalid`
/// for a proof that does not verify or an identity the policy does not admit
/// (one key for both, so the answer does not tell which; the reason goes to
/// the log), `login.error.workload-identity.unavailable` when the platform
/// could not be asked (try again).
class TomWorkloadIdentityAuthentication extends TomRequestAuthenticator {
  /// A provider of [verifiers] (each under its `platform`) and [policy].
  TomWorkloadIdentityAuthentication({
    required List<TomWorkloadIdentityVerifier> verifiers,
    required this.policy,
    this.maxCacheFor = const Duration(minutes: 15),
    this.maxCacheEntries = 10000,
    DateTime Function()? clock,
  }) : verifiers = {for (final v in verifiers) v.platform: v},
       _clock = clock ?? tomNow;

  /// The `Authorization` scheme a request carries a proof under:
  /// `Workload <platform> <proof>`.
  static const String scheme = 'workload';

  /// The verifiers by platform.
  final Map<String, TomWorkloadIdentityVerifier> verifiers;

  /// The application's policy.
  final TomWorkloadIdentityPolicy policy;

  /// The longest a result is cached.
  final Duration maxCacheFor;

  /// The most proofs cached.
  final int maxCacheEntries;

  final DateTime Function() _clock;

  final LinkedHashMap<String, ({TomWorkloadAdmitted admitted, DateTime until})>
  _cache = LinkedHashMap();

  /// How many proofs were verified (not answered from the cache).
  int verifications = 0;

  /// The workload [credential] proves, admitted.
  Future<TomWorkloadAdmitted> admit(
    TomWorkloadIdentityCredential credential,
  ) async {
    final now = _clock();
    final cacheKey = _cacheKey(credential);
    final cached = _cache[cacheKey];
    if (cached != null) {
      if (now.isBefore(cached.until)) return cached.admitted;
      _cache.remove(cacheKey);
    }
    final verifier = verifiers[credential.platform];
    if (verifier == null) {
      throw refused('no verifier for the platform ${credential.platform}');
    }
    final TomWorkloadIdentity identity;
    try {
      verifications++;
      identity = await verifier.verify(credential.proof);
    } on TomWorkloadIdentityException catch (e) {
      if (e.isTransient) {
        tomLog.warn(
          'A workload identity of ${credential.platform} could not be '
          'checked: $e',
        );
        throw TomLoginException(
          'login.error.workload-identity.unavailable',
          'The workload identity could not be checked now; try again.',
          reason: TomLoginFailure.providerError,
        );
      }
      throw refused('${e.reason} — $e');
    }
    final admission = await policy.admit(identity);
    if (admission == null) {
      throw refused('the policy does not admit ${identity.key}');
    }
    final admitted = TomWorkloadAdmitted(identity, admission);
    if (!identity.singleUse) {
      final cap = now.add(maxCacheFor);
      final until = identity.expiresAt.isBefore(cap) ? identity.expiresAt : cap;
      if (now.isBefore(until)) {
        if (_cache.length >= maxCacheEntries) _evict(now);
        _cache[cacheKey] = (admitted: admitted, until: until);
      }
    }
    return admitted;
  }

  /// How many proofs are cached.
  int get cacheSize => _cache.length;

  /// Forgets every cached result (a policy changed).
  void clearCache() => _cache.clear();

  void _evict(DateTime now) {
    _cache.removeWhere((_, entry) => !now.isBefore(entry.until));
    while (_cache.length >= maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  static String _cacheKey(TomWorkloadIdentityCredential credential) => sha256
      .convert(utf8.encode('${credential.platform}\n${credential.proof}'))
      .toString();

  /// The one refusal, with [why] for the log.
  static TomLoginException refused(String why) {
    tomLog.info('A workload identity was refused: $why');
    return TomLoginException(
      'login.error.workload-identity.invalid',
      'The workload identity was refused.',
      reason: TomLoginFailure.accountProblem,
    );
  }

  @override
  bool readsAuthorizationScheme(String scheme) =>
      scheme == TomWorkloadIdentityAuthentication.scheme;

  /// A request with `Authorization: Workload <platform> <proof>` runs as the
  /// admitted principal; a refused proof is answered 401, an identity that
  /// could not be checked 503.
  @override
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  ) async {
    final header = request.headers['authorization'];
    if (header == null) return null;
    final parts = header.trim().split(RegExp(r'\s+'));
    if (parts.first.toLowerCase() != scheme) return null;
    if (parts.length != 3) {
      return const TomRequestAuthenticationRefused(
        errorKey: 'login.error.workload-identity.invalid',
        message: 'The Workload authorization is `Workload <platform> <proof>`.',
        headers: {'www-authenticate': 'Workload'},
      );
    }
    try {
      final admitted = await admit(
        TomWorkloadIdentityCredential(platform: parts[1], proof: parts[2]),
      );
      return TomRequestAuthenticated(admitted.admission.tenantedPrincipal);
    } on TomLoginException catch (e) {
      final unavailable = e.reason == TomLoginFailure.providerError;
      return TomRequestAuthenticationRefused(
        status: unavailable ? 503 : 401,
        errorKey: e.key,
        message: e.clientMessage('The workload identity was refused.'),
        headers: unavailable
            ? const {}
            : const {'www-authenticate': 'Workload'},
      );
    }
  }
}

// =============================================================================
// THE AUTHENTICATION SERVICE
// =============================================================================

/// A [TomAuthenticationService] that signs workloads in with a
/// [TomWorkloadIdentityCredential] through [authentication] and hands every
/// other credential to [delegate].
///
/// ```dart
/// TomAuthenticationServer.globalSettingUserAuthenticationService =
///     TomWorkloadIdentityAuthenticationService(
///       authentication: workloads,
///       delegate: myPasswordService,
///     );
/// ```
class TomWorkloadIdentityAuthenticationService
    implements TomAuthenticationService {
  /// Creates the service.
  const TomWorkloadIdentityAuthenticationService({
    required this.authentication,
    this.delegate,
    this.satisfiesSecondFactor = true,
  });

  /// The provider.
  final TomWorkloadIdentityAuthentication authentication;

  /// The service that handles every other credential; `null` admits
  /// workloads only.
  final TomAuthenticationService? delegate;

  /// Whether a verified workload also satisfies the second factor. `true` by
  /// default: a workload has no second factor to give, and its platform's
  /// proof is the whole of its sign-in.
  final bool satisfiesSecondFactor;

  @override
  Future<TomAuthenticationInfo> authenticateUser(
    TomAuthenticationData authData,
  ) async {
    final credential = authData.key;
    if (credential is! TomWorkloadIdentityCredential) {
      final next = delegate;
      if (next == null) {
        throw TomLoginException(
          'login.error.workload-identity.credential-not-supported',
          'This deployment admits workload identities only, and the login '
              'carried a ${credential.runtimeType}',
          reason: TomLoginFailure.providerError,
        );
      }
      return next.authenticateUser(authData);
    }
    final admitted = await authentication.admit(credential);
    final principal = admitted.admission.tenantedPrincipal;
    authData.username = principal.username;
    return TomAuthenticationInfo(
      principal,
      admitted.admission.acd,
      secondFactorSatisfied: satisfiesSecondFactor,
    );
  }
}
