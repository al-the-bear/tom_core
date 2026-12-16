/// What a quorum holds and who approves it: [TomQuorumPolicy] with its
/// [TomQuorumRule]s, the approvers ([TomQuorumApproverSet] of
/// [TomQuorumApprover]s) and [TomQuorumException], a refused quorum step.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../little_things/server_exception.dart';

/// A refusal of the quorum, keyed `quorum.<area>.<condition>`, with the HTTP
/// [status] the quorum endpoints answer it with.
class TomQuorumException extends TomServerException {
  /// A refusal [key] with [defaultUserMessage], answered [status].
  TomQuorumException(
    super.key,
    super.defaultUserMessage, {
    this.status = 409,
    super.parameters,
  }) : super(clientThrow: true);

  /// The status the quorum endpoints answer it with.
  final int status;
}

// =============================================================================
// APPROVERS
// =============================================================================

/// One approver: a public key of a [TomSignatures] algorithm, or a principal
/// who approves by signing in — or both, either sufficing.
class TomQuorumApprover {
  /// An approver named [id], approving with [publicKey] under [algorithm],
  /// or as the signed-in principal [username].
  TomQuorumApprover({
    required this.id,
    this.publicKey,
    this.algorithm,
    this.username,
  }) {
    if (id.isEmpty ||
        (publicKey == null && username == null) ||
        (publicKey != null && algorithm == null)) {
      throw TomQuorumException(
        'quorum.approvers.invalid',
        "Approver '$id' needs an id and a public key with its algorithm, or "
            'a username.',
        status: 422,
        parameters: {'approver': id},
      );
    }
  }

  /// The approver's id, unique in its set.
  final String id;

  /// The public key, raw, in [algorithm]'s encoding.
  final Uint8List? publicKey;

  /// The [TomSignatures] name of the key's algorithm.
  final String? algorithm;

  /// The principal who approves by signing in.
  final String? username;

  /// The approver as JSON (the key base64).
  Map<String, Object?> toJson() => {
    'id': id,
    if (publicKey != null) 'publicKey': base64.encode(publicKey!),
    if (algorithm != null) 'algorithm': algorithm,
    if (username != null) 'username': username,
  };

  /// The approver in [json]; throws `quorum.approvers.invalid`.
  factory TomQuorumApprover.fromJson(Object? json) {
    if (json is! Map) {
      throw TomQuorumException(
        'quorum.approvers.invalid',
        'An approver must be a map.',
        status: 422,
      );
    }
    final key = json['publicKey'];
    Uint8List? publicKey;
    if (key != null) {
      try {
        publicKey = base64.decode(base64.normalize('$key'.trim()));
      } on FormatException {
        throw TomQuorumException(
          'quorum.approvers.invalid',
          "Approver '${json['id']}' has a public key that is not base64.",
          status: 422,
          parameters: {'approver': '${json['id']}'},
        );
      }
    }
    return TomQuorumApprover(
      id: '${json['id'] ?? ''}',
      publicKey: publicKey,
      algorithm: json['algorithm'] == null ? null : '${json['algorithm']}',
      username: json['username'] == null ? null : '${json['username']}',
    );
  }
}

/// `M` of `N` approvers: [threshold] of [approvers].
class TomQuorumApproverSet {
  /// The set; throws `quorum.approvers.invalid` unless the ids are unique and
  /// `1 <= threshold <= approvers.length`.
  TomQuorumApproverSet(List<TomQuorumApprover> approvers, this.threshold)
    : approvers = List.unmodifiable(approvers) {
    final ids = {for (final a in approvers) a.id};
    if (ids.length != approvers.length ||
        threshold < 1 ||
        threshold > approvers.length) {
      throw TomQuorumException(
        'quorum.approvers.invalid',
        'An approver set needs unique approver ids and a threshold between 1 '
            'and the number of approvers (${approvers.length}), not '
            '$threshold.',
        status: 422,
      );
    }
  }

  /// The approvers.
  final List<TomQuorumApprover> approvers;

  /// How many of them must approve.
  final int threshold;

  /// The approver with id [id], or `null`.
  TomQuorumApprover? byId(String id) {
    for (final a in approvers) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// The set as JSON.
  Map<String, Object?> toJson() => {
    'threshold': threshold,
    'approvers': [for (final a in approvers) a.toJson()],
  };

  /// The set in [json]; throws `quorum.approvers.invalid`.
  factory TomQuorumApproverSet.fromJson(Object? json) {
    if (json is! Map || json['approvers'] is! List) {
      throw TomQuorumException(
        'quorum.approvers.invalid',
        'An approver set is a map with `approvers` and `threshold`.',
        status: 422,
      );
    }
    final threshold = json['threshold'];
    return TomQuorumApproverSet([
      for (final a in json['approvers'] as List) TomQuorumApprover.fromJson(a),
    ], threshold is int ? threshold : int.tryParse('$threshold') ?? 0);
  }
}

// =============================================================================
// THE POLICY
// =============================================================================

/// Which requests need a quorum: an endpoint by its route and methods, or any
/// endpoint protected by a [permission].
class TomQuorumRule {
  /// A rule matching requests whose method is one of [methods] (any when
  /// empty) to the endpoint whose route is [path] (its declared URI, e.g.
  /// `/admin/users/<id>`; a trailing `*` matches every route beginning with
  /// what precedes it), or to an endpoint protected by the resource key
  /// [permission]. At least one of [path] and [permission].
  TomQuorumRule({this.methods = const {}, this.path, this.permission}) {
    if (path == null && permission == null) {
      throw TomQuorumException(
        'quorum.config.invalid_rule',
        'A quorum rule names a path, a permission, or both.',
        status: 500,
      );
    }
  }

  /// The methods it applies to, upper case; empty for every method.
  final Set<String> methods;

  /// The endpoint route it applies to.
  final String? path;

  /// The resource key it applies to.
  final String? permission;

  /// Whether a request of [method] to the endpoint routed as [route] and
  /// protected by [permissions] needs the quorum.
  bool matches(String method, String route, Iterable<String> permissions) {
    if (methods.isNotEmpty && !methods.contains(method.toUpperCase())) {
      return false;
    }
    final p = path;
    if (p != null) {
      final routeMatches = p.endsWith('*')
          ? route.startsWith(p.substring(0, p.length - 1))
          : route == p;
      if (!routeMatches) return false;
    }
    final key = permission;
    return key == null || permissions.contains(key);
  }
}

/// The principal a proposal runs as, resolved for its requester when the
/// process that held the request is not the one that runs it.
typedef TomQuorumRequesterResolver =
    Future<TomPrincipal?> Function(String username, String? tenant);

/// Which operations need a quorum, the approvers at first start, and how long
/// a proposal waits.
class TomQuorumPolicy {
  /// A policy.
  TomQuorumPolicy({
    required this.rules,
    required this.approvers,
    this.proposalLifetime = const Duration(days: 7),
    this.resolveRequester,
  });

  /// The operations under the quorum.
  final List<TomQuorumRule> rules;

  /// The approver set until a quorum changes it (the store's set wins once one
  /// is recorded).
  final TomQuorumApproverSet approvers;

  /// How long a proposal waits for its signatures.
  final Duration proposalLifetime;

  /// Resolves a requester's principal for a proposal held by another process
  /// (or before a restart); without it such a proposal fails to run with
  /// `quorum.requester.unresolved`.
  final TomQuorumRequesterResolver? resolveRequester;

  /// The rule a request matches, or `null`.
  TomQuorumRule? ruleFor(
    String method,
    String route,
    Iterable<String> permissions,
  ) {
    for (final rule in rules) {
      if (rule.matches(method, route, permissions)) return rule;
    }
    return null;
  }
}
