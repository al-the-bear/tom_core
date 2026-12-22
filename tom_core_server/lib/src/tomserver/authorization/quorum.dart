/// M-of-N quorum approval: a request to an operation under a quorum does not
/// run when it arrives. It is stored as a **proposal** and answered `202` with
/// the proposal's id; it runs — as the requester, exactly once — when `M` of
/// the `N` approvers have signed the proposal's digest.
///
/// ## The pieces
///
/// - [TomQuorumPolicy]: which operations need a quorum ([TomQuorumRule]: an
///   endpoint's route and methods, or a permission — a resource key the
///   endpoint is protected by), the approvers at first start
///   ([TomQuorumApproverSet]: `M` of `N` [TomQuorumApprover]s, each a public
///   key of an algorithm of tom_crypto's `TomSignatures` — Ed25519, ML-DSA-65
///   or the composite ML-DSA-65 + Ed25519 — or a principal who approves by
///   signing in) and how long a proposal waits.
/// - [TomQuorumProposal]: the request as it will run — method, path, the
///   canonical body — its digest, the requester, the expiry, the status and the
///   signatures collected.
/// - [TomQuorumStore]: where proposals and the current approver set live —
///   [TomMemoryQuorumStore], or `TomSqlQuorumStore` over `tom_quorum_proposal`.
/// - [TomQuorum]: the installed quorum. The endpoint pipeline asks it, after an
///   endpoint's access check, whether a request is held
///   ([TomQuorum.holdIfRequired]); approvers [TomQuorum.sign] (or
///   [TomQuorum.reject]); the requester may [TomQuorum.withdraw]. The `M`-th
///   valid signature replays the stored request through the server's router
///   ([TomQuorum.globalSettingExecutor]) as the requester.
///
/// ## What an approver signs
///
/// The UTF-8 text `tom-quorum-approval-v1\n<digest>` ([TomQuorumProposal.approvalMessage]);
/// a rejection `tom-quorum-rejection-v1\n<digest>`. The digest covers the
/// proposal's id, kind, method, path, content type, body, requester and expiry,
/// so a signature for one proposal answers no other.
///
/// ## Changing the approvers
///
/// The approver set is changed only by a proposal of its own
/// ([TomQuorum.proposeApprovers]) that the **current** set approves by its
/// threshold. Signatures count only from approvers of the current set.
///
/// Every step — a proposal held, a signature accepted or refused, a rejection,
/// a withdrawal, an expiry, a run and its outcome, an approver change — is
/// recorded in the audit trail under the target `quorum.proposal`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../audit/audit_record.dart';
import '../audit/audit_trail.dart';
import '../transactions/transaction_manager.dart';

import 'quorum_policy.dart';
import 'quorum_proposal.dart';

// =============================================================================
// THE QUORUM
// =============================================================================

/// The installed quorum: holds requests as proposals, collects signatures and
/// runs a proposal once its quorum is met.
class TomQuorum {
  /// A quorum under [policy], keeping proposals in [store] (in this process
  /// by default), running an approved request through [executor] (the
  /// server's router by default, [globalSettingExecutor]).
  TomQuorum({
    required this.policy,
    TomQuorumStore? store,
    this.executor,
    DateTime Function()? clock,
  }) : store = store ?? TomMemoryQuorumStore(),
       _clock = clock ?? tomNow;

  /// The request-context key marking a request a quorum approved: it is not
  /// held again.
  static const String approvedContextKey = 'tom.quorum.approved';

  /// The audit target of every quorum step.
  static const String auditTarget = 'quorum.proposal';

  /// What runs an approved request; `TomServer.start` sets it to its router.
  static Future<Response> Function(Request request)? globalSettingExecutor;

  /// The policy.
  final TomQuorumPolicy policy;

  /// Where proposals live.
  final TomQuorumStore store;

  /// What runs an approved request; [globalSettingExecutor] when `null`.
  final Future<Response> Function(Request request)? executor;

  final DateTime Function() _clock;
  static final Random _random = Random.secure();

  static TomQuorum? _current;

  /// The installed quorum, or `null`: nothing is held.
  static TomQuorum? get current => _current;

  /// Installs [quorum].
  static void install(TomQuorum quorum) => _current = quorum;

  /// Removes the installed quorum.
  static void reset() => _current = null;

  /// The approver set in force: the store's, else the policy's.
  Future<TomQuorumApproverSet> currentApprovers() async =>
      await store.approvers() ?? policy.approvers;

  /// The `202` holding [request] to the endpoint routed as [route] and
  /// protected by [permissions] as a proposal, or `null` when the request
  /// needs no quorum or is the run of an approved proposal.
  ///
  /// [method] matches the rules instead of the request's own method: a
  /// protocol binding passes its operation's, so a rule naming the operation
  /// holds it on every route that reaches it.
  ///
  /// Called by the endpoint pipeline after the endpoint's access check, in the
  /// requester's zone; the body is read here and kept canonical.
  Future<Response?> holdIfRequired(
    Request request, {
    required String route,
    String? method,
    Iterable<String> permissions = const [],
  }) async {
    if (request.context[approvedContextKey] != null) return null;
    if (policy.ruleFor(method ?? request.method, route, permissions) == null) {
      return null;
    }
    final contentType = request.headers['content-type'] ?? '';
    final body = await request.read().fold<List<int>>(
      <int>[],
      (all, chunk) => all..addAll(chunk),
    );
    final uri = request.requestedUri;
    final proposal = await propose(
      kind: TomQuorumProposalKind.request,
      method: request.method,
      uri: uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path,
      contentType: contentType,
      body: body,
    );
    return acceptedResponse(proposal, await currentApprovers());
  }

  /// Records a proposal of [kind] for the request [method] [uri] with [body],
  /// made by the principal in the current zone, and audits it.
  Future<TomQuorumProposal> propose({
    required TomQuorumProposalKind kind,
    required String method,
    required String uri,
    required String contentType,
    required List<int> body,
  }) async {
    final principal = getFromCurrentZone<TomPrincipal>();
    final now = _clock();
    final proposal = TomQuorumProposal(
      id: _newId(),
      kind: kind,
      method: method.toUpperCase(),
      uri: uri,
      contentType: contentType,
      body: TomQuorumProposal.canonicalBody(contentType, body),
      requester: principal?.username ?? TomAuditActor.systemUsername,
      requesterTenant: principal?.tenant ?? TomTenantContext.currentId,
      createdAt: now,
      expiresAt: now.add(policy.proposalLifetime),
      requesterPrincipal: principal,
    );
    await store.insert(proposal);
    await _audit(
      TomAuditAction.create,
      proposal,
      TomAuditOutcome.succeeded,
      'held ${proposal.kind.name} ${proposal.method} ${proposal.uri} for its '
      'quorum (digest ${proposal.digest})',
    );
    return proposal;
  }

  /// Proposes replacing the approver set with [set]; it takes effect when the
  /// current set approves it.
  Future<TomQuorumProposal> proposeApprovers(TomQuorumApproverSet set) =>
      propose(
        kind: TomQuorumProposalKind.approvers,
        method: 'PUT',
        uri: '/quorum/approvers',
        contentType: 'application/json',
        body: utf8.encode(jsonEncode(set.toJson())),
      );

  /// The proposal [id], an open one past its expiry marked expired first.
  ///
  /// Throws `quorum.proposal.unknown` (404).
  Future<TomQuorumProposal> proposal(String id) async {
    final found = await store.find(id);
    if (found == null) {
      throw TomQuorumException(
        'quorum.proposal.unknown',
        'There is no proposal $id.',
        status: 404,
        parameters: {'proposal': id},
      );
    }
    return _expireIfLapsed(found);
  }

  /// Every proposal, newest first; [status] narrows it. Lapsed open ones are
  /// marked expired.
  Future<List<TomQuorumProposal>> proposals({TomQuorumStatus? status}) async {
    final all = await store.list();
    final current = [for (final p in all) await _expireIfLapsed(p)];
    return [
      for (final p in current)
        if (status == null || p.status == status) p,
    ];
  }

  /// Adds [approverId]'s approval of proposal [id]: [signature] (base64) over
  /// [TomQuorumProposal.approvalMessage] for a key approver, or — with no
  /// signature — the signed-in principal of a username approver. The approval
  /// that meets the threshold runs the proposal, exactly once.
  ///
  /// Throws `quorum.proposal.unknown`, `quorum.proposal.not_pending`,
  /// `quorum.proposal.expired`, `quorum.signature.not_an_approver`,
  /// `quorum.signature.invalid` and `quorum.signature.duplicate`; each refusal
  /// is audited as denied.
  Future<TomQuorumProposal> sign(
    String id,
    String approverId, {
    String? signature,
  }) => _addSignature(id, approverId, signature, rejects: false);

  /// Adds [approverId]'s rejection, signed over
  /// [TomQuorumProposal.rejectionMessage] (or by its signed-in principal). The
  /// proposal is rejected once the threshold can no longer be met.
  Future<TomQuorumProposal> reject(
    String id,
    String approverId, {
    String? signature,
  }) => _addSignature(id, approverId, signature, rejects: true);

  /// Withdraws proposal [id]; only its requester may.
  ///
  /// Throws `quorum.withdraw.not_requester` (403) for anyone else.
  Future<TomQuorumProposal> withdraw(String id) async {
    final principal = getFromCurrentZone<TomPrincipal>();
    while (true) {
      final current = await _open(id);
      if (principal == null || principal.username != current.requester) {
        await _audit(
          TomAuditAction.update,
          current,
          TomAuditOutcome.denied,
          'withdrawal refused: not the requester',
        );
        throw TomQuorumException(
          'quorum.withdraw.not_requester',
          'Only the requester withdraws a proposal.',
          status: 403,
          parameters: {'proposal': id},
        );
      }
      final withdrawn = current.copyWith(status: TomQuorumStatus.withdrawn);
      if (await store.replace(withdrawn, current.version)) {
        await _audit(
          TomAuditAction.update,
          withdrawn,
          TomAuditOutcome.succeeded,
          'withdrawn by its requester',
        );
        return withdrawn;
      }
    }
  }

  Future<TomQuorumProposal> _addSignature(
    String id,
    String approverId,
    String? signature, {
    required bool rejects,
  }) async {
    while (true) {
      final current = await _open(id);
      final set = await currentApprovers();
      final approver = set.byId(approverId);
      if (approver == null) {
        throw await _refused(
          current,
          'quorum.signature.not_an_approver',
          "'$approverId' is not an approver",
          403,
        );
      }
      if (current.signatures.any((s) => s.approverId == approverId)) {
        throw await _refused(
          current,
          'quorum.signature.duplicate',
          "'$approverId' has signed this proposal already",
          409,
        );
      }
      if (!await _verify(approver, current, signature, rejects: rejects)) {
        throw await _refused(
          current,
          'quorum.signature.invalid',
          "the signature of '$approverId' does not verify over this "
              "proposal's digest",
          403,
        );
      }
      final signed = current.copyWith(
        signatures: [
          ...current.signatures,
          TomQuorumSignature(
            approverId: approverId,
            signature: signature,
            at: _clock(),
            rejects: rejects,
          ),
        ],
      );
      final approvals = signed.approvalsUnder(set).length;
      final rejections = signed.rejectionsUnder(set).length;
      final met = approvals >= set.threshold;
      final unreachable = set.approvers.length - rejections < set.threshold;
      final next = met
          ? signed.copyWith(status: TomQuorumStatus.executing)
          : unreachable
          ? signed.copyWith(status: TomQuorumStatus.rejected)
          : signed;
      // Conditional on the version read: of two signatures racing to meet
      // the threshold, one claims the run and the other reads again and finds
      // the proposal no longer open.
      if (!await store.replace(next, current.version)) continue;
      await _audit(
        TomAuditAction.update,
        next,
        TomAuditOutcome.succeeded,
        "${rejects ? 'rejected' : 'approved'} by '$approverId' "
        '($approvals of ${set.threshold})',
      );
      if (unreachable && !met) {
        await _audit(
          TomAuditAction.update,
          next,
          TomAuditOutcome.denied,
          'rejected: the threshold can no longer be met',
        );
      }
      return met ? _run(next) : next;
    }
  }

  Future<bool> _verify(
    TomQuorumApprover approver,
    TomQuorumProposal proposal,
    String? signature, {
    required bool rejects,
  }) async {
    if (signature == null) {
      final principal = getFromCurrentZone<TomPrincipal>();
      return approver.username != null &&
          principal != null &&
          principal.authenticated &&
          principal.username == approver.username;
    }
    final key = approver.publicKey;
    if (key == null) return false;
    final Uint8List bytes;
    try {
      bytes = base64.decode(base64.normalize(signature.trim()));
    } on FormatException {
      return false;
    }
    return TomSignatures.verify(
      approver.algorithm!,
      key,
      rejects ? proposal.rejectionMessage : proposal.approvalMessage,
      bytes,
    );
  }

  /// Runs the claimed [proposal] (status executing) and records its outcome.
  Future<TomQuorumProposal> _run(TomQuorumProposal proposal) async {
    int status;
    String body;
    var outcome = TomAuditOutcome.succeeded;
    try {
      if (proposal.kind == TomQuorumProposalKind.approvers) {
        final set = TomQuorumApproverSet.fromJson(
          jsonDecode(utf8.decode(proposal.body)),
        );
        await store.setApprovers(set);
        status = 200;
        body = jsonEncode(set.toJson());
      } else {
        final response = await _replay(proposal);
        status = response.statusCode;
        body = await response.readAsString();
        if (status >= 400) outcome = TomAuditOutcome.failed;
      }
    } on Object catch (error) {
      status = error is TomQuorumException ? error.status : 500;
      body = jsonEncode({
        'error': error is TomException ? error.key : '$error',
      });
      outcome = TomAuditOutcome.failed;
    }
    final finished = proposal.copyWith(
      status: outcome == TomAuditOutcome.succeeded
          ? TomQuorumStatus.executed
          : TomQuorumStatus.failed,
      resultStatus: status,
      resultBody: body.length > 4096 ? body.substring(0, 4096) : body,
    );
    // The claim is this caller's alone, so the write cannot lose a race.
    await store.replace(finished, proposal.version);
    await _audit(
      TomAuditAction.execute,
      finished,
      outcome,
      'ran ${finished.kind.name} ${finished.method} ${finished.uri} as '
      "'${finished.requester}': $status",
      actor: finished.requesterPrincipal == null
          ? TomAuditActor(username: finished.requester)
          : TomAuditActor.fromPrincipal(finished.requesterPrincipal),
    );
    return finished;
  }

  /// [proposal]'s request through the executor, as its requester.
  Future<Response> _replay(TomQuorumProposal proposal) async {
    final run = executor ?? globalSettingExecutor;
    if (run == null) {
      throw TomQuorumException(
        'quorum.executor.missing',
        'No executor runs approved requests; TomServer.start sets one.',
        status: 500,
      );
    }
    final principal =
        proposal.requesterPrincipal ??
        await policy.resolveRequester?.call(
          proposal.requester,
          proposal.requesterTenant,
        );
    if (principal == null) {
      throw TomQuorumException(
        'quorum.requester.unresolved',
        "The requester '${proposal.requester}' could not be resolved to run "
            'the proposal.',
        status: 500,
        parameters: {'requester': proposal.requester},
      );
    }
    final request = Request(
      proposal.method,
      Uri.parse('http://localhost${proposal.uri}'),
      body: proposal.body,
      headers: {
        if (proposal.contentType.isNotEmpty)
          'content-type': proposal.contentType,
      },
      context: {approvedContextKey: proposal.id},
    );
    Future<Response> inZone() => TomTransactionManager.runInTransactionScope(
      () => runZoned(
        () => run(request),
        zoneValues: {
          TomPrincipal: principal,
          Request: request,
          TomRequestId: TomRequestId(),
        },
      ),
    );
    final tenant = proposal.requesterTenant;
    return tenant == null ? inZone() : TomTenantContext.run(tenant, inZone);
  }

  Future<TomQuorumProposal> _open(String id) async {
    final current = await proposal(id);
    if (current.status == TomQuorumStatus.expired) {
      throw TomQuorumException(
        'quorum.proposal.expired',
        'Proposal $id expired before its quorum was met.',
        parameters: {'proposal': id},
      );
    }
    if (!current.status.isOpen) {
      throw TomQuorumException(
        'quorum.proposal.not_pending',
        'Proposal $id is ${current.status.name}.',
        parameters: {'proposal': id, 'status': current.status.name},
      );
    }
    return current;
  }

  Future<TomQuorumProposal> _expireIfLapsed(TomQuorumProposal p) async {
    if (!p.status.isOpen || _clock().isBefore(p.expiresAt)) return p;
    final expired = p.copyWith(status: TomQuorumStatus.expired);
    if (!await store.replace(expired, p.version)) {
      return (await store.find(p.id)) ?? p;
    }
    await _audit(
      TomAuditAction.update,
      expired,
      TomAuditOutcome.failed,
      'expired before its quorum was met',
    );
    return expired;
  }

  Future<TomQuorumException> _refused(
    TomQuorumProposal proposal,
    String key,
    String why,
    int status,
  ) async {
    await _audit(
      TomAuditAction.update,
      proposal,
      TomAuditOutcome.denied,
      'signature refused: $why',
    );
    return TomQuorumException(
      key,
      'The signature was refused: $why.',
      status: status,
      parameters: {'proposal': proposal.id},
    );
  }

  Future<void> _audit(
    TomAuditAction action,
    TomQuorumProposal proposal,
    TomAuditOutcome outcome,
    String detail, {
    TomAuditActor? actor,
  }) => TomAuditTrail.recordAction(
    action: action,
    target: auditTarget,
    targetKey: proposal.id,
    outcome: outcome,
    detail: detail,
    actor: actor,
  );

  /// The `202` answering a held request: the proposal's id, digest, expiry,
  /// the threshold and the approvers, and a `Location` naming it.
  static Response acceptedResponse(
    TomQuorumProposal proposal,
    TomQuorumApproverSet approvers,
  ) => Response(
    202,
    body: jsonEncode({
      'proposalId': proposal.id,
      'status': proposal.status.name,
      'digest': proposal.digest,
      'expiresAt': proposal.expiresAt.toUtc().toIso8601String(),
      'threshold': approvers.threshold,
      'approvers': [for (final a in approvers.approvers) a.id],
    }),
    headers: {
      TomHeader.contentType: TomMimeType.json.toHeaderValue(),
      'location': '/quorum/proposals/${proposal.id}',
    },
  );

  // 18 bytes encode to 24 base64url characters without padding.
  String _newId() =>
      'qp_${base64Url.encode([for (var i = 0; i < 18; i++) _random.nextInt(256)])}';
}
