/// The server identity's endpoints: the key and its words, and the signed
/// answer to a client's nonce.
///
/// Answered only while a [TomServerIdentity] is installed
/// ([TomServerIdentity.current]); `404` otherwise. Public: the answer holds
/// public keys and a signature only, and a client asks before it trusts the
/// server with anything.
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../endpoints/endpoint_annotation.dart';
import 'server_identity.dart';

/// The `/server-identity` endpoints.
@tomReflector
@tomService
abstract class TomServerIdentityService {
  /// `GET /server-identity` — the key, its fingerprint and words, when it was
  /// made and the statements of the keys it replaced: what a client shows
  /// before anyone compares. Proves nothing; the `POST` does.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.get],
    uri: "/server-identity",
    produces: TomMimeType.json,
    logRequests: false,
  )
  Future<Response> describe();

  /// `POST /server-identity` — `{"nonce": <32 bytes, base64>, "oneTimeKey":
  /// true?}`, answered with [TomServerIdentity.present]: the key, the
  /// server's nonce and start, the signature over them, the key-change
  /// statements and, on request, a one-time key with its id. `400` for a
  /// nonce that is not 32 bytes.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: "/server-identity",
    produces: TomMimeType.json,
    logRequests: false,
  )
  Future<Response> prove(Request request);
}

/// The default [TomServerIdentityService]: answers from
/// [TomServerIdentity.current].
@tomReflector
@tomComponent
class TomServerIdentityServer implements TomServerIdentityService {
  @override
  Future<Response> describe() async {
    final identity = TomServerIdentity.current;
    if (identity == null) return _none();
    return _json(200, {
      'publicKey': base64.encode(identity.publicKey),
      'algorithm': identity.algorithm.name,
      'fingerprint': identity.fingerprint,
      'words': identity.words,
      'created': identity.created.toIso8601String(),
      if (identity.changes.isNotEmpty)
        'changes': [for (final c in identity.changes) c.toJson()],
    });
  }

  @override
  Future<Response> prove(Request request) async {
    final identity = TomServerIdentity.current;
    if (identity == null) return _none();
    final List<int> nonce;
    final bool oneTimeKey;
    try {
      final body = jsonDecode(await request.readAsString());
      nonce = base64.decode((body as Map)['nonce'] as String);
      oneTimeKey = body['oneTimeKey'] == true;
    } on Object {
      return _json(400, {'error': 'a nonce of 32 bytes (base64) is expected'});
    }
    if (nonce.length != tomServerIdentityNonceLength) {
      return _json(400, {'error': 'a nonce of 32 bytes (base64) is expected'});
    }
    return _json(
      200,
      await identity.present(clientNonce: nonce, oneTimeKey: oneTimeKey),
    );
  }

  static Response _none() => Response.notFound(
    'This server has no identity key.',
    headers: {TomHeader.contentType: TomMimeType.plainText.toHeaderValue()},
  );

  static Response _json(int status, Map<String, Object?> body) => Response(
    status,
    body: jsonEncode(body),
    headers: {
      TomHeader.contentType: TomMimeType.json.toHeaderValue(),
      'cache-control': 'no-store',
    },
  );
}
