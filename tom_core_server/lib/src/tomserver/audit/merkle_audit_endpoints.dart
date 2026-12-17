/// The audit log endpoints: the tree head of the Merkle log backing the audit
/// trail, a record's inclusion proof, and the consistency proof between two
/// heads — what a client checks the trail with, keeping the heads it verified
/// in tom_crypto's `TomTreeHeadBook`.
///
/// Answered while the installed audit sink is a [TomMerkleAuditSink]; `404`
/// otherwise. The head and the consistency proofs carry nothing of the
/// records, so any signed-in principal reads them; a record's leaf is the
/// record, so its proof is the auditor's.
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../endpoints/endpoint_annotation.dart';
import 'audit_sink.dart';
import 'audit_trail.dart';
import 'merkle_audit_sink.dart';
import 'merkle_log.dart';

/// The `/audit/log` endpoints.
@tomReflector
@tomService
abstract class TomAuditLogService {
  /// `GET /audit/log/head` — the current tree head, signed when the sink has
  /// a signer: `{logId, treeSize, rootHash, timestamp, keyId?, signature?}`.
  @TomAuthenticatedAccess()
  @TomEndpoint(methods: [TomHttpMethod.get], uri: "/audit/log/head")
  Future<Response> head();

  /// `GET /audit/log/consistency?first=&second=` — the consistency proof
  /// between the trees of `first` and `second` (default the current size)
  /// leaves: `{first, second, proof}`, the proof base64 hashes.
  @TomAuthenticatedAccess()
  @TomEndpoint(methods: [TomHttpMethod.get], uri: "/audit/log/consistency")
  Future<Response> consistency(Request request);

  /// `GET /audit/log/entries/<index>?treeSize=` — leaf [index] with its
  /// inclusion proof in the tree of `treeSize` (default the current size)
  /// leaves: `{leafIndex, treeSize, leaf, leafHash, proof}`, `leaf` the
  /// entry's JSON in base64.
  @TomRoleAccess([tomAuditorRole])
  @TomEndpoint(methods: [TomHttpMethod.get], uri: "/audit/log/entries/<index>")
  Future<Response> entry(Request request, String index);

  /// `GET /audit/log/records/<id>?treeSize=` — the leaf of the audit record
  /// [id] with its inclusion proof, as [entry] answers it.
  @TomRoleAccess([tomAuditorRole])
  @TomEndpoint(methods: [TomHttpMethod.get], uri: "/audit/log/records/<id>")
  Future<Response> record(Request request, String id);
}

/// The default [TomAuditLogService]: answers from the installed
/// [TomMerkleAuditSink].
@tomReflector
@tomComponent
class TomAuditLogServer implements TomAuditLogService {
  @override
  Future<Response> head() => _answer((sink) async {
    final signer = sink.signer;
    if (signer == null) return _json(200, (await sink.log.head()).toJson());
    return _json(200, (await sink.log.signedHead(signer)).toJson());
  });

  @override
  Future<Response> consistency(Request request) => _answer((sink) async {
    final query = request.url.queryParameters;
    final first = _int(query['first'], 'first');
    final second = query['second'] == null
        ? await sink.log.size()
        : _int(query['second'], 'second');
    final proof = await sink.log.consistencyProof(first, second: second);
    return _json(200, {
      'first': first,
      'second': second,
      'proof': [for (final h in proof) base64.encode(h)],
    });
  });

  @override
  Future<Response> entry(Request request, String index) =>
      _answer((sink) async {
        final leaf = await sink.log.leaf(_int(index, 'index'));
        return _proved(sink, request, leaf);
      });

  @override
  Future<Response> record(Request request, String id) => _answer(
    (sink) async => _proved(sink, request, await sink.log.leafByKey(id)),
  );

  static Future<Response> _proved(
    TomMerkleAuditSink sink,
    Request request,
    TomMerkleLeaf? leaf,
  ) async {
    if (leaf == null) {
      return _json(404, {'error': 'audit.merkle.unknown_leaf'});
    }
    final treeSizeText = request.url.queryParameters['treeSize'];
    final treeSize = treeSizeText == null
        ? await sink.log.size()
        : _int(treeSizeText, 'treeSize');
    final proof = await sink.log.inclusionProof(leaf.index, treeSize: treeSize);
    return _json(200, {
      'leafIndex': leaf.index,
      'treeSize': treeSize,
      'leaf': base64.encode(leaf.data),
      'leafHash': base64.encode(leaf.hash),
      'proof': [for (final h in proof) base64.encode(h)],
    });
  }

  static int _int(String? text, String name) {
    final value = text == null ? null : int.tryParse(text);
    if (value == null || value < 0) {
      throw TomAuditException(
        'audit.merkle.malformed_request',
        "'$name' must be a whole number of 0 or more, not '$text'.",
      );
    }
    return value;
  }

  static Future<Response> _answer(
    Future<Response> Function(TomMerkleAuditSink sink) body,
  ) async {
    final sink = TomAuditTrail.sink;
    if (sink is! TomMerkleAuditSink) {
      return _json(404, {'error': 'audit.merkle.not_installed'});
    }
    try {
      return await body(sink);
    } on TomAuditException catch (refused) {
      final status = _statusOf[refused.key];
      if (status == null) rethrow;
      return _json(status, {'error': refused.key});
    }
  }

  /// The refusals a request causes, by key; any other failure is the
  /// server's and goes to the pipeline's error handling.
  static const Map<String, int> _statusOf = {
    'audit.merkle.malformed_request': 400,
    'audit.merkle.index_out_of_range': 400,
    'audit.merkle.size_out_of_range': 400,
  };

  static Response _json(int status, Object body) => Response(
    status,
    body: jsonEncode(body),
    headers: {TomHeader.contentType: TomMimeType.json.toHeaderValue()},
  );
}
