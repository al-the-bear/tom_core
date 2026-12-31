/// Signed webhook deliveries: an HMAC-SHA256 over the event id, the send
/// time and the body, with a secret per endpoint and the previous secret
/// still accepted while a rotation runs.
///
/// | Header | Content |
/// | ------ | ------- |
/// | [TomWebhookSigner.eventIdHeader] `x-tom-event-id` | the event's id (the message id) |
/// | [TomWebhookSigner.timestampHeader] `x-tom-timestamp` | when it was sent, in seconds since the epoch |
/// | [TomWebhookSigner.signatureHeader] `x-tom-signature` | `sha256=` and the hex HMAC-SHA256 of `<id>.<timestamp>.<body>` |
///
/// The sender signs with the current secret; a receiver accepts the current
/// and the previous one, so a rotation never refuses a delivery in flight.
/// A delivery whose timestamp lies more than [TomWebhookSigner.defaultTolerance]
/// from the receiver's clock is refused, so a captured delivery cannot be
/// replayed later. `TomWebhookTransport` signs with it, and
/// `TomItemAuthorizationWebhook` verifies the item-authorization events with
/// it.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'message.dart';

/// Signs and verifies webhook deliveries with an endpoint's secret — see the
/// library documentation.
class TomWebhookSigner {
  /// A signer with the endpoint's [secret]; [previousSecret] is the one it
  /// replaced, still accepted by [verify] during a rotation.
  TomWebhookSigner(this.secret, {this.previousSecret}) {
    if (secret.isEmpty || (previousSecret?.isEmpty ?? false)) {
      throw TomMessagingException(
        'messaging.webhook.secret_empty',
        'A webhook signing secret must not be empty.',
      );
    }
  }

  /// The header carrying the event id.
  static const String eventIdHeader = 'x-tom-event-id';

  /// The header carrying the send time.
  static const String timestampHeader = 'x-tom-timestamp';

  /// The header carrying the signature.
  static const String signatureHeader = 'x-tom-signature';

  /// How far a delivery's timestamp may lie from now, either way.
  static const Duration defaultTolerance = Duration(minutes: 5);

  /// The secret deliveries are signed with.
  final String secret;

  /// The secret before the last rotation, still accepted, or `null`.
  final String? previousSecret;

  /// The signature header value for [body] sent as event [eventId] at
  /// [timestamp] (seconds since the epoch) with [secret].
  static String signatureOf(
    String secret,
    String eventId,
    String timestamp,
    String body,
  ) {
    final mac = Hmac(sha256, utf8.encode(secret));
    return 'sha256=${mac.convert(utf8.encode('$eventId.$timestamp.$body'))}';
  }

  /// The three headers of a delivery of [body] as event [eventId], sent at
  /// [at] (now unless given), signed with [secret].
  Map<String, String> headersFor(String eventId, String body, {DateTime? at}) {
    final timestamp =
        '${(at ?? tomNow()).toUtc().millisecondsSinceEpoch ~/ 1000}';
    return {
      eventIdHeader: eventId,
      timestampHeader: timestamp,
      signatureHeader: signatureOf(secret, eventId, timestamp, body),
    };
  }

  /// Verifies a delivery of [body] with [headers] (names in any case): signed
  /// with [secret] or [previousSecret], and sent within [tolerance] of
  /// [clock]'s now. Answers the event id.
  ///
  /// Throws [TomMessagingException] — `messaging.webhook.signature_invalid`
  /// for a missing or wrong signature, `messaging.webhook.timestamp_stale`
  /// for a delivery outside [tolerance].
  String verify(
    Map<String, String> headers,
    String body, {
    Duration tolerance = defaultTolerance,
    DateTime Function()? clock,
  }) {
    final lower = {
      for (final entry in headers.entries) entry.key.toLowerCase(): entry.value,
    };
    final eventId = lower[eventIdHeader];
    final timestamp = lower[timestampHeader];
    final signature = lower[signatureHeader];
    final secrets = [secret, ?previousSecret];
    if (eventId == null ||
        timestamp == null ||
        signature == null ||
        !secrets.any(
          (s) => _equal(signatureOf(s, eventId, timestamp, body), signature),
        )) {
      throw TomMessagingException(
        'messaging.webhook.signature_invalid',
        'The webhook delivery is not signed with the endpoint\'s secret.',
      );
    }
    final seconds = int.tryParse(timestamp);
    final sent = seconds == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
    if (sent == null ||
        (clock ?? tomNow)().difference(sent).abs() > tolerance) {
      throw TomMessagingException(
        'messaging.webhook.timestamp_stale',
        'The webhook delivery is too old or from the future.',
        parameters: {'timestamp': timestamp},
      );
    }
    return eventId;
  }

  /// Compares in time independent of where the strings differ.
  static bool _equal(String a, String b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return difference == 0;
  }
}
