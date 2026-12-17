// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Kubernetes service-account tokens, verified: what a pod proves it runs
/// as.
///
/// The pod mounts a projected service-account token for an audience of the
/// verifier's choosing (a `serviceAccountToken` volume source with
/// `audience` and `expirationSeconds`) and sends it.
/// [TomKubernetesTokenVerifier] checks it one of two ways:
///
/// - **by the cluster's issuer** ([TomKubernetesTokenVerifier.new]): the
///   token is a JWT the cluster signs; its key set is the issuer's
///   (`<issuer>/.well-known/openid-configuration`, or the API server's
///   `/openid/v1/jwks`), so the verifier needs no access to the cluster;
/// - **by the TokenReview API** ([TomKubernetesTokenVerifier.tokenReview]):
///   the API server decides, with the verifier's own credentials, which also
///   refuses a token whose pod or service account was deleted.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'identity_token.dart';
import 'workload_identity.dart';

/// Verifies Kubernetes service-account tokens.
///
/// The [TomWorkloadIdentity] it answers:
///
/// - `account` — the namespace;
/// - `principal` — `system:serviceaccount:<namespace>:<name>`;
/// - attributes `serviceAccount`, `serviceAccountUid` and, from a bound
///   token, `pod`, `podUid`, `node`.
class TomKubernetesTokenVerifier extends TomWorkloadIdentityVerifier {
  /// A verifier by the cluster's [issuer]: tokens for one of [audiences],
  /// signed by [keys] (default the issuer's discovered key set). With
  /// [namespaces] not empty only those namespaces are accepted (reason
  /// `namespace`), with [serviceAccounts] not empty only those
  /// `<namespace>/<name>` (reason `service_account`); [requirePod] refuses a
  /// token bound to no pod (reason `pod`) — a legacy secret token, which
  /// carries no expiry either and is refused as `expired` anyway.
  TomKubernetesTokenVerifier({
    required String issuer,
    required Set<String> audiences,
    this.namespaces = const {},
    this.serviceAccounts = const {},
    this.requirePod = true,
    TomJsonWebKeySet? keys,
    http.Client? httpClient,
    Duration skew = const Duration(seconds: 60),
    DateTime Function()? clock,
  }) : audiences = Set.unmodifiable(audiences),
       check = TomIdentityTokenCheck(
         platform: TomWorkloadPlatform.kubernetes,
         keys:
             keys ??
             TomJsonWebKeySet.discover(
               issuer,
               httpClient: httpClient,
               clock: clock,
             ),
         issuers: {issuer},
         audiences: audiences,
         skew: skew,
         clock: clock,
       ),
       _apiServer = null,
       _bearer = null,
       _http = httpClient,
       _clock = clock ?? tomNow,
       reviewValidity = Duration.zero;

  /// A verifier by the TokenReview API of the API server at [apiServer],
  /// asked with the bearer token [bearer] answers (the verifier's own
  /// service account's, which needs `create` on `tokenreviews`). An identity
  /// counts until the token's own `exp`, at most [reviewValidity]. The other
  /// parameters as for the issuer verifier. [httpClient] carries the
  /// cluster's certificate authority.
  TomKubernetesTokenVerifier.tokenReview({
    required Uri apiServer,
    required Future<String> Function() bearer,
    required Set<String> audiences,
    this.namespaces = const {},
    this.serviceAccounts = const {},
    this.requirePod = true,
    this.reviewValidity = const Duration(minutes: 5),
    http.Client? httpClient,
    DateTime Function()? clock,
  }) : audiences = Set.unmodifiable(audiences),
       check = null,
       _apiServer = apiServer,
       _bearer = bearer,
       _http = httpClient ?? http.Client(),
       _clock = clock ?? tomNow;

  /// The accepted audiences.
  final Set<String> audiences;

  /// The accepted namespaces; empty accepts any.
  final Set<String> namespaces;

  /// The accepted `<namespace>/<name>`; empty accepts any.
  final Set<String> serviceAccounts;

  /// Whether a token must be bound to a pod.
  final bool requirePod;

  /// The longest a TokenReview verification counts.
  final Duration reviewValidity;

  /// The token checks of an issuer verifier; `null` for a TokenReview one.
  final TomIdentityTokenCheck? check;

  final Uri? _apiServer;
  final Future<String> Function()? _bearer;
  final http.Client? _http;
  final DateTime Function() _clock;

  /// The prefix of a service account's user name.
  static const String userPrefix = 'system:serviceaccount:';

  @override
  String get platform => TomWorkloadPlatform.kubernetes;

  @override
  Future<TomWorkloadIdentity> verify(String proof) async {
    final tokenCheck = check;
    if (tokenCheck != null) {
      final claims = await tokenCheck.verify(proof);
      return _identity(
        username: tomClaimAt(claims, ['sub']),
        namespace: tomClaimAt(claims, ['kubernetes.io', 'namespace']),
        serviceAccountUid: tomClaimAt(claims, [
          'kubernetes.io',
          'serviceaccount',
          'uid',
        ]),
        pod: tomClaimAt(claims, ['kubernetes.io', 'pod', 'name']),
        podUid: tomClaimAt(claims, ['kubernetes.io', 'pod', 'uid']),
        node: tomClaimAt(claims, ['kubernetes.io', 'node', 'name']),
        expiresAt: TomIdentityTokenCheck.expiryOf(claims),
      );
    }
    return _review(proof);
  }

  Future<TomWorkloadIdentity> _review(String token) async {
    final uri = _apiServer!.resolve(
      '/apis/authentication.k8s.io/v1/tokenreviews',
    );
    final http.Response response;
    try {
      response = await _http!
          .post(
            uri,
            headers: {
              'authorization': 'Bearer ${await _bearer!()}',
              'content-type': 'application/json',
              'accept': 'application/json',
            },
            body: jsonEncode({
              'apiVersion': 'authentication.k8s.io/v1',
              'kind': 'TokenReview',
              'spec': {'token': token, 'audiences': audiences.toList()},
            }),
          )
          .timeout(const Duration(seconds: 10));
    } on Object catch (e) {
      throw TomWorkloadIdentityException.unavailable(
        platform,
        'The TokenReview API at $uri cannot be reached.',
        rootException: e,
      );
    }
    if (response.statusCode != 200 && response.statusCode != 201) {
      throw TomWorkloadIdentityException.unavailable(
        platform,
        'The TokenReview API answered ${response.statusCode}.',
        statusCode: response.statusCode,
      );
    }
    final Map<String, Object?> status;
    try {
      final json = jsonDecode(response.body) as Map<String, Object?>;
      status = (json['status'] as Map? ?? const {}).cast<String, Object?>();
    } on Object catch (e) {
      throw TomWorkloadIdentityException.unavailable(
        platform,
        'The TokenReview API\'s answer is no TokenReview.',
        rootException: e,
      );
    }
    if (status['authenticated'] != true) {
      throw TomWorkloadIdentityException.refused(
        platform,
        'not_authenticated',
        'The API server does not authenticate the token: '
            '${status['error'] ?? 'no reason given'}.',
      );
    }
    final granted = (status['audiences'] as List? ?? const [])
        .whereType<String>();
    if (!granted.any(audiences.contains)) {
      throw TomWorkloadIdentityException.refused(
        platform,
        'audience',
        'The token is meant for ${granted.toList()}, not for us.',
      );
    }
    final user = (status['user'] as Map? ?? const {}).cast<String, Object?>();
    final extra = (user['extra'] as Map? ?? const {}).cast<String, Object?>();
    String? extraValue(String name) {
      final values = extra['authentication.kubernetes.io/$name'];
      return values is List && values.isNotEmpty ? '${values.first}' : null;
    }

    final now = _clock();
    var expiresAt = now.add(reviewValidity);
    final exp = _unverifiedExpiry(token);
    if (exp != null && exp.isBefore(expiresAt)) expiresAt = exp;
    final username = user['username'] is String
        ? user['username'] as String
        : null;
    return _identity(
      username: username,
      namespace: _namespaceOf(username),
      serviceAccountUid: user['uid'] is String ? user['uid'] as String : null,
      pod: extraValue('pod-name'),
      podUid: extraValue('pod-uid'),
      node: extraValue('node-name'),
      expiresAt: expiresAt,
    );
  }

  TomWorkloadIdentity _identity({
    required String? username,
    required String? namespace,
    required String? serviceAccountUid,
    required String? pod,
    required String? podUid,
    required String? node,
    required DateTime expiresAt,
  }) {
    if (username == null ||
        !username.startsWith(userPrefix) ||
        namespace == null ||
        _namespaceOf(username) != namespace) {
      throw TomWorkloadIdentityException.refused(
        platform,
        'principal',
        'The token is no service account\'s ($username).',
      );
    }
    final name = username.substring(userPrefix.length + namespace.length + 1);
    if (namespaces.isNotEmpty && !namespaces.contains(namespace)) {
      throw TomWorkloadIdentityException.refused(
        platform,
        'namespace',
        'The namespace $namespace is not accepted.',
      );
    }
    if (serviceAccounts.isNotEmpty &&
        !serviceAccounts.contains('$namespace/$name')) {
      throw TomWorkloadIdentityException.refused(
        platform,
        'service_account',
        'The service account $namespace/$name is not accepted.',
      );
    }
    if (requirePod && pod == null) {
      throw TomWorkloadIdentityException.refused(
        platform,
        'pod',
        'The token is bound to no pod.',
      );
    }
    return TomWorkloadIdentity(
      platform: platform,
      account: namespace,
      principal: username,
      expiresAt: expiresAt,
      attributes: {
        'serviceAccount': name,
        'serviceAccountUid': ?serviceAccountUid,
        'pod': ?pod,
        'podUid': ?podUid,
        'node': ?node,
      },
    );
  }

  static String? _namespaceOf(String? username) {
    if (username == null || !username.startsWith(userPrefix)) return null;
    final rest = username.substring(userPrefix.length).split(':');
    return rest.length == 2 && rest[0].isNotEmpty && rest[1].isNotEmpty
        ? rest[0]
        : null;
  }

  /// The `exp` of a token the API server has verified, read without checking
  /// its signature again: only ever shortens how long the review counts.
  static DateTime? _unverifiedExpiry(String token) {
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      final claims = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      final exp = claims is Map ? claims['exp'] : null;
      return exp is num
          ? DateTime.fromMillisecondsSinceEpoch(
              (exp * 1000).round(),
              isUtc: true,
            )
          : null;
    } on Object {
      return null;
    }
  }
}
