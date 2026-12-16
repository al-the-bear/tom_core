/// The quorum's endpoints: the proposals, signing (or uploading signatures made
/// offline), rejecting, withdrawing, and the approver set and its change.
///
/// Answered only while a [TomQuorum] is installed; `404` otherwise. Signing
/// and rejecting are public: a key approver's signature is its own
/// authorization, so a signature made offline may be uploaded by anyone; a
/// username approver signs in. Reading the proposals, withdrawing and proposing
/// an approver change need a signed-in principal.
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../endpoints/endpoint_annotation.dart';
import 'quorum.dart';
import 'quorum_policy.dart';
import 'quorum_proposal.dart';

/// The `/quorum` endpoints.
@tomReflector
@tomService
abstract class TomQuorumService {
  /// `GET /quorum/proposals` — every proposal, newest first; `?status=pending`
  /// narrows it.
  @TomAuthenticatedAccess()
  @TomEndpoint(methods: [TomHttpMethod.get], uri: "/quorum/proposals")
  Future<Response> listProposals(Request request);

  /// `GET /quorum/proposals/<id>` — one proposal: what it runs, its digest,
  /// the signatures so far and, once run, its outcome.
  @TomAuthenticatedAccess()
  @TomEndpoint(methods: [TomHttpMethod.get], uri: "/quorum/proposals/<id>")
  Future<Response> getProposal(String id);

  /// `POST /quorum/proposals/<id>/sign` — one approval,
  /// `{"approverId": …, "signature": …}` (base64 over the approval message;
  /// no signature for a signed-in username approver).
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: "/quorum/proposals/<id>/sign",
  )
  Future<Response> sign(Request request, String id);

  /// `POST /quorum/proposals/<id>/signatures` — approvals made offline,
  /// `{"signatures": [{"approverId": …, "signature": …}, …]}`, added in
  /// order; the first refusal stops and is answered.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: "/quorum/proposals/<id>/signatures",
  )
  Future<Response> uploadSignatures(Request request, String id);

  /// `POST /quorum/proposals/<id>/reject` — one rejection, signed over the
  /// rejection message.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: "/quorum/proposals/<id>/reject",
  )
  Future<Response> reject(Request request, String id);

  /// `POST /quorum/proposals/<id>/withdraw` — withdrawn by its requester.
  @TomAuthenticatedAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: "/quorum/proposals/<id>/withdraw",
  )
  Future<Response> withdraw(String id);

  /// `GET /quorum/approvers` — the approver set in force.
  @TomAuthenticatedAccess()
  @TomEndpoint(methods: [TomHttpMethod.get], uri: "/quorum/approvers")
  Future<Response> approvers();

  /// `PUT /quorum/approvers` — proposes a new approver set,
  /// `{"threshold": …, "approvers": [...]}`; answered `202` with the
  /// proposal, which the current set must approve.
  @TomAuthenticatedAccess()
  @TomEndpoint(methods: [TomHttpMethod.put], uri: "/quorum/approvers")
  Future<Response> proposeApprovers(Request request);
}

/// The default [TomQuorumService]: answers from [TomQuorum.current].
@tomReflector
@tomComponent
class TomQuorumServer implements TomQuorumService {
  @override
  Future<Response> listProposals(Request request) => _answer((quorum) async {
    final status = request.url.queryParameters['status'];
    final all = await quorum.proposals(
      status: status == null ? null : TomQuorumStatus.values.byName(status),
    );
    return _json(200, {
      'proposals': [for (final p in all) p.toJson()],
    });
  });

  @override
  Future<Response> getProposal(String id) => _answer(
    (quorum) async => _json(200, (await quorum.proposal(id)).toJson()),
  );

  @override
  Future<Response> sign(Request request, String id) => _answer((quorum) async {
    final body = await _body(request);
    final signed = await quorum.sign(
      id,
      '${body['approverId'] ?? ''}',
      signature: body['signature'] as String?,
    );
    return _json(200, signed.toJson());
  });

  @override
  Future<Response> uploadSignatures(Request request, String id) =>
      _answer((quorum) async {
        final body = await _body(request);
        final signatures = body['signatures'];
        if (signatures is! List || signatures.isEmpty) {
          return _json(400, {'error': 'quorum.signature.malformed'});
        }
        TomQuorumProposal? last;
        for (final entry in signatures) {
          if (entry is! Map) {
            return _json(400, {'error': 'quorum.signature.malformed'});
          }
          last = await quorum.sign(
            id,
            '${entry['approverId'] ?? ''}',
            signature: entry['signature'] as String?,
          );
          if (!last.status.isOpen) break;
        }
        return _json(200, last!.toJson());
      });

  @override
  Future<Response> reject(Request request, String id) =>
      _answer((quorum) async {
        final body = await _body(request);
        final rejected = await quorum.reject(
          id,
          '${body['approverId'] ?? ''}',
          signature: body['signature'] as String?,
        );
        return _json(200, rejected.toJson());
      });

  @override
  Future<Response> withdraw(String id) => _answer(
    (quorum) async => _json(200, (await quorum.withdraw(id)).toJson()),
  );

  @override
  Future<Response> approvers() => _answer(
    (quorum) async => _json(200, (await quorum.currentApprovers()).toJson()),
  );

  @override
  Future<Response> proposeApprovers(Request request) => _answer((quorum) async {
    final set = TomQuorumApproverSet.fromJson(await _body(request));
    final proposal = await quorum.proposeApprovers(set);
    return TomQuorum.acceptedResponse(
      proposal,
      await quorum.currentApprovers(),
    );
  });

  static Future<Map<String, Object?>> _body(Request request) async {
    try {
      final decoded = jsonDecode(await request.readAsString());
      if (decoded is Map<String, Object?>) return decoded;
    } on FormatException {
      // Answered as malformed below.
    }
    throw TomQuorumException(
      'quorum.request.malformed',
      'The request body must be a JSON object.',
      status: 400,
    );
  }

  /// [body] under the installed quorum, its refusals answered with their
  /// status and key; `404` without a quorum.
  static Future<Response> _answer(
    Future<Response> Function(TomQuorum quorum) body,
  ) async {
    final quorum = TomQuorum.current;
    if (quorum == null) {
      return _json(404, {'error': 'quorum.not_installed'});
    }
    try {
      return await body(quorum);
    } on TomQuorumException catch (refused) {
      return _json(refused.status, {
        'error': refused.key,
        'message': refused.clientMessage('The quorum refused the request.'),
      });
    } on ArgumentError {
      return _json(400, {'error': 'quorum.request.malformed'});
    }
  }

  static Response _json(int status, Object body) => Response(
    status,
    body: jsonEncode(body),
    headers: {TomHeader.contentType: TomMimeType.json.toHeaderValue()},
  );
}
