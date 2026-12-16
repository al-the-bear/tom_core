/// Requests signed with a device's own key, for clients without a session:
/// every request carries its signature, and the server checks it as it checks
/// a challenge answer — against the key the application's
/// [TomDeviceKeyDirectory] holds.
///
/// **Off until installed** ([TomKeySignedRequests.install]). Then
/// `tomDefaultAuthenticationMiddleware` reads the [TomKeySignedRequests.header]
/// of a request that presents no other credential: the key id, the time, a
/// nonce and the signature over [TomKeySignedRequests.messageOf] — the method,
/// the path with its query, the SHA-256 of the body, the time and the nonce.
/// A request is accepted when the signature verifies, the time is within
/// [TomKeySignedRequests.maxSkew] of the server's, and the nonce has not been
/// seen for that key within the window — so a captured request cannot be sent
/// again. It runs as the key's principal, in the key's tenant.
///
/// A refused signature leaves the request unauthenticated, with the reason in
/// the log, as a refused API key does: what it may then reach is the access
/// control's decision.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'key_challenge_sign_in.dart';

/// The signed-request check, installed process-wide.
class TomKeySignedRequests {
  /// The check: keys from [directory], a request's time accepted within
  /// [maxSkew] of the server's.
  TomKeySignedRequests({
    required this.directory,
    this.maxSkew = const Duration(minutes: 5),
  });

  /// The request header carrying the signature.
  static const String header = 'x-tom-key-signature';

  /// The domain label of a request's signed text.
  static const String requestLabel = 'tom-key-request-v1';

  /// The application's device keys.
  final TomDeviceKeyDirectory directory;

  /// How far a request's time may be from the server's, either way.
  final Duration maxSkew;

  static TomKeySignedRequests? _current;

  /// The installed check, or `null`: signed requests are not read.
  static TomKeySignedRequests? get current => _current;

  /// Installs [check].
  static void install(TomKeySignedRequests check) => _current = check;

  /// Removes the installed check.
  static void reset() => _current = null;

  /// The text a client signs for a request: the domain label, the key id,
  /// the method (upper case), the path with its query as sent, the time
  /// (ISO 8601, as in the header), the nonce and the base64url SHA-256 of the
  /// body, one per line, UTF-8.
  static Uint8List messageOf({
    required String keyId,
    required String method,
    required String pathAndQuery,
    required String time,
    required String nonce,
    required List<int> body,
  }) => Uint8List.fromList(
    utf8.encode(
      [
        requestLabel,
        keyId,
        method.toUpperCase(),
        pathAndQuery,
        time,
        nonce,
        base64Url.encode(sha256.convert(body).bytes).replaceAll('=', ''),
      ].join('\n'),
    ),
  );

  /// The header value carrying [keyId], [time], [nonce] and [signature]
  /// (base64url): `keyId=…;time=…;nonce=…;signature=…`.
  static String headerOf({
    required String keyId,
    required String time,
    required String nonce,
    required String signature,
  }) => 'keyId=$keyId;time=$time;nonce=$nonce;signature=$signature';

  /// The path with its query of [request], as the client signed it.
  static String pathAndQueryOf(Request request) {
    final uri = request.requestedUri;
    return uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
  }

  /// The key that signed [request], whose body is [body], or `null` when the
  /// request carries no signature or the signature is refused (the reason
  /// logged).
  Future<TomDeviceKey?> authenticate(Request request, List<int> body) async {
    final value = request.headers[header];
    if (value == null) return null;
    final fields = _fieldsOf(value);
    final keyId = fields['keyId'];
    final time = fields['time'];
    final nonce = fields['nonce'];
    final signature = fields['signature'] == null
        ? null
        : TomKeyChallengeAuthentication.decodeBase64Url(fields['signature']!);
    if (keyId == null ||
        time == null ||
        nonce == null ||
        nonce.isEmpty ||
        nonce.length > 128 ||
        signature == null) {
      return _refused('the signature header is malformed');
    }
    final at = DateTime.tryParse(time);
    final now = tomNow();
    if (at == null || at.difference(now).abs() > maxSkew) {
      return _refused('the request time is missing or outside the window');
    }
    final key = await directory.lookup(keyId);
    if (key == null) return _refused('the key is unknown');
    if (key.revoked) return _refused('the key is revoked');
    final message = messageOf(
      keyId: keyId,
      method: request.method,
      pathAndQuery: pathAndQueryOf(request),
      time: time,
      nonce: nonce,
      body: body,
    );
    if (!await TomSignatures.verify(
      key.algorithm,
      key.publicKey,
      message,
      signature,
    )) {
      return _refused('the signature does not verify');
    }
    // After the signature, so nobody can spend another key's nonces; held
    // until the time can no longer be accepted.
    if (!await TomKeyChallengeStore.resolve().claimNonce(
      nonce,
      keyId,
      at.add(maxSkew),
    )) {
      return _refused('the nonce was used before');
    }
    return key;
  }

  static Map<String, String> _fieldsOf(String value) => {
    for (final part in value.split(';'))
      if (part.contains('='))
        part.substring(0, part.indexOf('=')).trim(): part
            .substring(part.indexOf('=') + 1)
            .trim(),
  };

  static TomDeviceKey? _refused(String why) {
    tomLog.warn(
      'Refused a key-signed request: $why. The request proceeds '
      'unauthenticated.',
    );
    return null;
  }
}
