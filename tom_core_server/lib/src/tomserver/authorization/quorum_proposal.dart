/// A held request and where it lives: [TomQuorumProposal] with its digest,
/// signatures ([TomQuorumSignature]) and status ([TomQuorumStatus]), and the
/// [TomQuorumStore] seam with [TomMemoryQuorumStore].
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'quorum_policy.dart';

// =============================================================================
// PROPOSALS
// =============================================================================

/// Where a proposal stands.
enum TomQuorumStatus {
  /// Waiting for signatures.
  pending,

  /// Claimed by the signature that completed it; running.
  executing,

  /// Ran; its outcome is recorded.
  executed,

  /// Ran and raised.
  failed,

  /// Lapsed before enough signatures arrived.
  expired,

  /// Withdrawn by its requester.
  withdrawn,

  /// Rejected by enough approvers that the threshold can no longer be met.
  rejected;

  /// Whether the proposal can still be signed.
  bool get isOpen => this == pending;
}

/// What a proposal does when approved.
enum TomQuorumProposalKind {
  /// Runs a held request.
  request,

  /// Replaces the approver set with the one in its body.
  approvers,
}

/// One approver's signature (or sign-in approval) on a proposal.
class TomQuorumSignature {
  /// [approverId]'s [signature] (base64; `null` for a principal's approval)
  /// at [at]; [rejects] for a rejection.
  const TomQuorumSignature({
    required this.approverId,
    required this.at,
    this.signature,
    this.rejects = false,
  });

  /// The approver.
  final String approverId;

  /// The signature, base64; `null` for an approval by a signed-in principal.
  final String? signature;

  /// When it was accepted.
  final DateTime at;

  /// Whether it rejects rather than approves.
  final bool rejects;

  /// As JSON.
  Map<String, Object?> toJson() => {
    'approverId': approverId,
    if (signature != null) 'signature': signature,
    'at': at.toUtc().toIso8601String(),
    if (rejects) 'rejects': true,
  };

  /// From JSON.
  factory TomQuorumSignature.fromJson(Map json) => TomQuorumSignature(
    approverId: '${json['approverId']}',
    signature: json['signature'] as String?,
    at: DateTime.parse('${json['at']}'),
    rejects: json['rejects'] == true,
  );
}

/// A request held for its quorum.
class TomQuorumProposal {
  /// A proposal; [digest] is derived from the rest.
  TomQuorumProposal({
    required this.id,
    required this.kind,
    required this.method,
    required this.uri,
    required this.contentType,
    required this.body,
    required this.requester,
    required this.createdAt,
    required this.expiresAt,
    this.requesterTenant,
    this.status = TomQuorumStatus.pending,
    this.signatures = const [],
    this.version = 0,
    this.resultStatus,
    this.resultBody,
    this.requesterPrincipal,
  }) : digest = digestOf(
         id: id,
         kind: kind,
         method: method,
         uri: uri,
         contentType: contentType,
         body: body,
         requester: requester,
         expiresAt: expiresAt,
       );

  /// The proposal's id.
  final String id;

  /// What it does when approved.
  final TomQuorumProposalKind kind;

  /// The held request's method.
  final String method;

  /// The held request's path with its query.
  final String uri;

  /// The held request's content type, or empty.
  final String contentType;

  /// The held request's body, canonical (JSON with sorted keys, else as sent).
  final Uint8List body;

  /// Who made the request.
  final String requester;

  /// The tenant it was made in.
  final String? requesterTenant;

  /// When it was held.
  final DateTime createdAt;

  /// When it lapses.
  final DateTime expiresAt;

  /// Where it stands.
  final TomQuorumStatus status;

  /// The signatures and rejections collected, in order.
  final List<TomQuorumSignature> signatures;

  /// The store's version of it, for conditional writes.
  final int version;

  /// The status the run answered.
  final int? resultStatus;

  /// The body the run answered, cut at 4,096 characters.
  final String? resultBody;

  /// The requester's principal, kept in this process only.
  final TomPrincipal? requesterPrincipal;

  /// What every approver signs over, base64url SHA-256.
  final String digest;

  /// The domain label of an approval.
  static const String approvalLabel = 'tom-quorum-approval-v1';

  /// The domain label of a rejection.
  static const String rejectionLabel = 'tom-quorum-rejection-v1';

  /// The bytes an approver signs to approve.
  Uint8List get approvalMessage =>
      Uint8List.fromList(utf8.encode('$approvalLabel\n$digest'));

  /// The bytes an approver signs to reject.
  Uint8List get rejectionMessage =>
      Uint8List.fromList(utf8.encode('$rejectionLabel\n$digest'));

  /// The digest of a proposal's fields: the base64url SHA-256 of the lines
  /// `tom-quorum-proposal-v1`, the id, the kind, the method, the path with its
  /// query, the content type, the base64url SHA-256 of the body, the requester
  /// and the expiry (ISO 8601, UTC).
  static String digestOf({
    required String id,
    required TomQuorumProposalKind kind,
    required String method,
    required String uri,
    required String contentType,
    required List<int> body,
    required String requester,
    required DateTime expiresAt,
  }) {
    final text = [
      'tom-quorum-proposal-v1',
      id,
      kind.name,
      method.toUpperCase(),
      uri,
      contentType,
      _b64url(sha256.convert(body).bytes),
      requester,
      expiresAt.toUtc().toIso8601String(),
    ].join('\n');
    return _b64url(sha256.convert(utf8.encode(text)).bytes);
  }

  /// [body] canonical for [contentType]: a JSON body re-encoded with sorted
  /// keys and no whitespace, anything else as it is.
  static Uint8List canonicalBody(String contentType, List<int> body) {
    if (contentType.toLowerCase().contains('json') && body.isNotEmpty) {
      try {
        final decoded = jsonDecode(utf8.decode(body));
        return Uint8List.fromList(utf8.encode(jsonEncode(_sorted(decoded))));
      } on FormatException {
        // Not JSON after all: kept as sent.
      }
    }
    return Uint8List.fromList(body);
  }

  static Object? _sorted(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((k) => '$k').toList()..sort();
      return {for (final k in keys) k: _sorted(value[k])};
    }
    if (value is List) return [for (final v in value) _sorted(v)];
    return value;
  }

  /// The approvals that count under [set]: those of approvers in it, each
  /// approver once.
  Set<String> approvalsUnder(TomQuorumApproverSet set) => {
    for (final s in signatures)
      if (!s.rejects && set.byId(s.approverId) != null) s.approverId,
  };

  /// The rejections that count under [set].
  Set<String> rejectionsUnder(TomQuorumApproverSet set) => {
    for (final s in signatures)
      if (s.rejects && set.byId(s.approverId) != null) s.approverId,
  };

  /// This proposal with the fields given replaced, the version advanced.
  TomQuorumProposal copyWith({
    TomQuorumStatus? status,
    List<TomQuorumSignature>? signatures,
    int? resultStatus,
    String? resultBody,
  }) => TomQuorumProposal(
    id: id,
    kind: kind,
    method: method,
    uri: uri,
    contentType: contentType,
    body: body,
    requester: requester,
    requesterTenant: requesterTenant,
    createdAt: createdAt,
    expiresAt: expiresAt,
    status: status ?? this.status,
    signatures: signatures ?? this.signatures,
    version: version + 1,
    resultStatus: resultStatus ?? this.resultStatus,
    resultBody: resultBody ?? this.resultBody,
    requesterPrincipal: requesterPrincipal,
  );

  /// As the store keeps it, and as the quorum endpoints answer it (the body
  /// base64).
  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'method': method,
    'uri': uri,
    'contentType': contentType,
    'body': base64.encode(body),
    'requester': requester,
    if (requesterTenant != null) 'requesterTenant': requesterTenant,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'expiresAt': expiresAt.toUtc().toIso8601String(),
    'status': status.name,
    'digest': digest,
    'signatures': [for (final s in signatures) s.toJson()],
    'version': version,
    if (resultStatus != null) 'resultStatus': resultStatus,
    if (resultBody != null) 'resultBody': resultBody,
  };

  /// The proposal in [json], as [toJson] wrote it.
  factory TomQuorumProposal.fromJson(Map json) => TomQuorumProposal(
    id: '${json['id']}',
    kind: TomQuorumProposalKind.values.byName('${json['kind']}'),
    method: '${json['method']}',
    uri: '${json['uri']}',
    contentType: '${json['contentType'] ?? ''}',
    body: base64.decode('${json['body'] ?? ''}'),
    requester: '${json['requester']}',
    requesterTenant: json['requesterTenant'] as String?,
    createdAt: DateTime.parse('${json['createdAt']}'),
    expiresAt: DateTime.parse('${json['expiresAt']}'),
    status: TomQuorumStatus.values.byName('${json['status']}'),
    signatures: [
      for (final s in (json['signatures'] as List?) ?? const [])
        TomQuorumSignature.fromJson(s as Map),
    ],
    version: json['version'] as int? ?? 0,
    resultStatus: json['resultStatus'] as int?,
    resultBody: json['resultBody'] as String?,
  );
}

String _b64url(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

// =============================================================================
// THE STORE
// =============================================================================

/// Where proposals and the current approver set live.
abstract class TomQuorumStore {
  /// Records a new [proposal].
  Future<void> insert(TomQuorumProposal proposal);

  /// The proposal [id], or `null`.
  Future<TomQuorumProposal?> find(String id);

  /// Every proposal, newest first; only those of [status] when given.
  Future<List<TomQuorumProposal>> list({TomQuorumStatus? status});

  /// Writes [proposal] (its version advanced by `copyWith`) when the stored
  /// version is still [expectedVersion]; whether it was written. Two writers
  /// racing on one proposal: one wins, the other reads again.
  Future<bool> replace(TomQuorumProposal proposal, int expectedVersion);

  /// The approver set a quorum last recorded, or `null` (the policy's then).
  Future<TomQuorumApproverSet?> approvers();

  /// Records [set] as the approver set.
  Future<void> setApprovers(TomQuorumApproverSet set);
}

/// A [TomQuorumStore] in this process.
class TomMemoryQuorumStore implements TomQuorumStore {
  final Map<String, TomQuorumProposal> _proposals = {};
  TomQuorumApproverSet? _approvers;

  @override
  Future<void> insert(TomQuorumProposal proposal) async =>
      _proposals[proposal.id] = proposal;

  @override
  Future<TomQuorumProposal?> find(String id) async => _proposals[id];

  @override
  Future<List<TomQuorumProposal>> list({TomQuorumStatus? status}) async => [
    for (final p in _proposals.values)
      if (status == null || p.status == status) p,
  ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  @override
  Future<bool> replace(TomQuorumProposal proposal, int expectedVersion) async {
    final stored = _proposals[proposal.id];
    if (stored == null || stored.version != expectedVersion) return false;
    _proposals[proposal.id] = proposal;
    return true;
  }

  @override
  Future<TomQuorumApproverSet?> approvers() async => _approvers;

  @override
  Future<void> setApprovers(TomQuorumApproverSet set) async => _approvers = set;
}
