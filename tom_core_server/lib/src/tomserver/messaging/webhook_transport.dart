/// Webhook delivery: a POST of the message to the URL that addresses it.
///
/// ## What a webhook needs from the shared shape
///
/// Nothing of its own, which is the third time that has been true.
/// [TomWebhookTransport] takes the same [TomMessage] and returns the same
/// [TomDeliveryReceipt] as SMTP and SMS; the channel's peculiarity — that the
/// "address" is a URL and the "message" is its own JSON — is carried by fields
/// the shared types already have. [TomRecipient.address] holds the endpoint,
/// [TomMessage.headers] holds the HTTP headers its own dartdoc always said it
/// would, and [TomMessage.toJson] is the body.
///
/// ## One endpoint per message, and why that is a refusal
///
/// A message addressed to two URLs is refused, permanently. The outbox retries
/// a *message*, not a recipient, so a POST that succeeded at one endpoint and
/// failed at another would be re-sent to both — and a webhook is not
/// idempotent: the far side would process it twice. Fan-out is expressed as two
/// messages, which the outbox then retries independently and correctly.
///
/// That is a constraint the other transports do not have, and it comes from the
/// channel rather than from this implementation: SMTP hands one submission to a
/// server that owns the per-recipient outcome and reports it back, which is
/// what [TomDeliveryReceipt.rejectedRecipients] exists for. HTTP has no such
/// server.
///
/// ## The classification rule
///
/// The transport's one judgement is whether a failure is worth repeating, and
/// for a webhook it is a single layer: the HTTP status, through
/// [TomDeliveryException.isTransientHttpStatus] — the same rule the SMS gateway
/// uses, because it is the same question. There is no second, payload-level
/// layer: an SMS gateway has one for its own reasons (a `200` carrying
/// `{"status":"failed"}` is an accepted request and a refused message), and a
/// webhook endpoint answers for itself with the status it returns.
///
/// ## Signing and encryption
///
/// An endpoint may have a signing secret and an encryption key, which
/// [TomWebhookTransport.endpointSecurity] answers per delivery
/// ([TomWebhookEndpointSecurity]). With a signer, every delivery carries the
/// event id (the message id), the send time and the signature
/// [TomWebhookSigner] computes over `<id>.<timestamp>.<body>`; a receiver
/// verifies it with the current or the previous secret. With an encryption
/// key, the body is a compact JWE (`RSA-OAEP-256`, `A256GCM`, `cty:
/// application/json`, content type `application/jose`) of the JSON, and the
/// signature covers the JWE, so a receiver verifies before it decrypts.
/// Without either, the delivery is the plain JSON.
///
/// ## The address guard
///
/// A webhook's URL comes from a tenant, so the transport connects only to
/// public addresses: [TomWebhookSettings.addressGuard] — a
/// [TomAddressGuard] unless switched off — refuses loopback, private,
/// link-local and metadata addresses after resolving the host, and again on
/// every redirect. A refused address is a permanent failure
/// (`messaging.webhook.address_refused`): trying again reaches the same
/// address. The installed forward proxy applies as to every framework call.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' show Client;
import 'package:pointycastle/export.dart' as pc;
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_kernel/tom_core_kernel_io.dart';

import '../authentication/jwe.dart';
import 'message.dart';
import 'message_transport.dart';
import 'webhook_signing.dart';

// =============================================================================
// SETTINGS
// =============================================================================

/// How the webhook transport calls an endpoint.
///
/// Deliberately small: the endpoint is addressed by the *message*, so nothing
/// here names a host. What is here is what a deployment decides once and every
/// call shares.
class TomWebhookSettings {
  /// How long to wait for the endpoint to answer.
  final Duration timeout;

  /// Headers applied to every call — an API key, a signature, a tenant id.
  ///
  /// **These win over [TomMessage.headers].** A message is composed by
  /// application code and the headers here carry the deployment's credential;
  /// letting the composing code overwrite one would let it strip the
  /// authentication off a call, which is not a decision a message gets to make.
  final Map<String, String> headers;

  /// How much of the endpoint's answer is kept in the receipt.
  ///
  /// A cap rather than the whole body, because the body is a stranger's and the
  /// receipt is logged: an endpoint that answers with a megabyte of HTML would
  /// otherwise put a megabyte of HTML in the log for every delivery.
  final int maxDetailChars;

  /// The guard every delivery's connection is checked by: by default a
  /// [TomAddressGuard] refusing loopback, private, link-local and metadata
  /// addresses; with `guardAddresses: false`, the server's installed guard
  /// (`httpClient.addressGuard`), if any.
  final TomAddressGuard? addressGuard;

  /// Creates webhook settings. [addressGuard] replaces the default guard
  /// (an allow list for a receiver on the deployment's own network);
  /// [guardAddresses] `false` drops it.
  TomWebhookSettings({
    this.timeout = const Duration(seconds: 30),
    Map<String, String>? headers,
    this.maxDetailChars = 512,
    TomAddressGuard? addressGuard,
    bool guardAddresses = true,
  }) : headers = Map.unmodifiable(headers ?? const {}),
       addressGuard =
           addressGuard ?? (guardAddresses ? TomAddressGuard() : null) {
    if (maxDetailChars < 0) {
      throw TomMessagingException(
        'messaging.webhook.bad_detail_cap',
        'maxDetailChars must not be negative.',
        parameters: {'maxDetailChars': maxDetailChars},
      );
    }
  }
}

/// What protects the deliveries to one endpoint: its signing secret and its
/// encryption key, either optional.
class TomWebhookEndpointSecurity {
  /// The endpoint's [signer] and [encryptionKey] (with its [encryptionKeyId],
  /// the JWE header's `kid`).
  const TomWebhookEndpointSecurity({
    this.signer,
    this.encryptionKey,
    this.encryptionKeyId,
  });

  /// Signs every delivery, or `null` for unsigned ones.
  final TomWebhookSigner? signer;

  /// The receiver's RSA public key (at least 2048 bits): with it, the body is
  /// a JWE only the receiver opens.
  final pc.RSAPublicKey? encryptionKey;

  /// The `kid` of [encryptionKey], or `null`.
  final String? encryptionKeyId;
}

/// Answers the [TomWebhookEndpointSecurity] of the [endpoint] a [message] is
/// delivered to, or `null` for a plain delivery.
typedef TomWebhookEndpointSecurityResolver =
    FutureOr<TomWebhookEndpointSecurity?> Function(
      Uri endpoint,
      TomMessage message,
    );

// =============================================================================
// TRANSPORT
// =============================================================================

/// Delivers a [TomMessageChannel.webhook] message by POSTing it to the URL in
/// its recipient's address.
///
/// The body is [TomMessage.toJson] encoded as `application/json` — the same
/// representation the outbox already round-trips, so what the endpoint receives
/// and what a queued message *is* cannot drift apart.
class TomWebhookTransport extends TomMessageTransport {
  /// The content type every call declares and every body is.
  static const String contentType = 'application/json; charset=utf-8';

  /// The content type of an encrypted delivery: a compact JWE.
  static const String encryptedContentType = 'application/jose';

  /// What a deployment decided once, for every call.
  final TomWebhookSettings settings;

  /// Opens the connection to [endpoint]. Injectable so the whole
  /// classification is testable against a scripted client without a socket —
  /// the same seam [TomSmsTransport.openChannel] provides.
  ///
  /// It takes the endpoint because, unlike SMTP and SMS, a webhook's host comes
  /// from the *message*: there is no configured server to cache a channel for,
  /// so one is opened per delivery and closed again.
  ///
  /// The default connects through the installed proxy, checked by
  /// [TomWebhookSettings.addressGuard].
  final TomServerChannel Function(Uri endpoint) openChannel;

  /// The signer and encryption key of the endpoint a delivery goes to, or
  /// `null` for plain deliveries — the deployment's store of subscriptions
  /// (a secret per endpoint, the previous one during a rotation).
  final TomWebhookEndpointSecurityResolver? endpointSecurity;

  /// Creates a webhook transport.
  TomWebhookTransport({
    TomWebhookSettings? settings,
    TomServerChannel Function(Uri endpoint)? openChannel,
    this.endpointSecurity,
  }) : settings = settings ?? TomWebhookSettings(),
       openChannel = openChannel ?? _guardedChannel(settings);

  static TomServerChannel Function(Uri) _guardedChannel(
    TomWebhookSettings? settings,
  ) {
    final guard = (settings ?? TomWebhookSettings()).addressGuard;
    return (endpoint) => TomServerChannel(
      endpoint.host,
      endpoint.hasPort
          ? endpoint.port
          : (endpoint.isScheme('https') ? 443 : 80),
      clientFactory: _GuardedClientFactory(guard),
    );
  }

  @override
  TomMessageChannel get channel => TomMessageChannel.webhook;

  @override
  Future<TomDeliveryReceipt> send(TomMessage message) async {
    checkSupported(message);
    final endpoint = _endpointOf(message);

    final security = await endpointSecurity?.call(endpoint, message);
    final channel = openChannel(endpoint);
    try {
      final (status, body) = await _exchangeOrDefer(
        endpoint,
        message,
        channel,
        security,
      );
      final detail = _truncated(body);

      if (status >= 200 && status < 300) {
        return TomDeliveryReceipt(
          messageId: message.id,
          outcome: TomDeliveryOutcome.delivered,
          detail: detail,
        );
      }

      final parameters = <String, Object?>{
        'messageId': message.id,
        'endpoint': endpoint.toString(),
        'httpStatus': status,
      };
      if (TomDeliveryException.isTransientHttpStatus(status)) {
        throw TomDeliveryException.transient(
          'messaging.webhook.refused',
          'The webhook endpoint answered $status.',
          statusCode: status,
          parameters: parameters,
        );
      }
      throw TomDeliveryException.permanent(
        'messaging.webhook.rejected',
        'The webhook endpoint answered $status.',
        statusCode: status,
        parameters: parameters,
      );
    } finally {
      channel.close();
    }
  }

  /// The single endpoint [message] addresses.
  ///
  /// Both refusals are permanent by construction: neither a second recipient
  /// nor a URL that is not HTTP becomes deliverable by being tried again.
  Uri _endpointOf(TomMessage message) {
    if (message.recipients.length != 1) {
      throw TomDeliveryException.permanent(
        'messaging.webhook.not_one_endpoint',
        'A webhook message addresses exactly one endpoint; this one names '
            '${message.recipients.length}. Send one message per endpoint, so '
            'the outbox can retry each without re-delivering the others.',
        parameters: {
          'messageId': message.id,
          'recipients': message.recipients.length,
        },
      );
    }
    final address = message.recipients.single.address;
    final endpoint = Uri.tryParse(address);
    if (endpoint == null ||
        !(endpoint.isScheme('http') || endpoint.isScheme('https')) ||
        endpoint.host.isEmpty) {
      throw TomDeliveryException.permanent(
        'messaging.webhook.bad_endpoint',
        'A webhook address must be an http or https URL.',
        parameters: {'messageId': message.id, 'endpoint': address},
      );
    }
    return endpoint;
  }

  Future<(int, String)> _exchangeOrDefer(
    Uri endpoint,
    TomMessage message,
    TomServerChannel channel,
    TomWebhookEndpointSecurity? security,
  ) async {
    try {
      return await _exchange(
        endpoint,
        message,
        channel,
        security,
      ).timeout(settings.timeout);
    } on TomDeliveryException {
      rethrow;
    } catch (error, stack) {
      final refused = _addressRefusal(error);
      if (refused != null) {
        throw TomDeliveryException.permanent(
          'messaging.webhook.address_refused',
          'The webhook endpoint ${endpoint.host} resolves to an address the '
              'guard refuses (${refused.parameters?['reason']}).',
          parameters: {
            'messageId': message.id,
            'host': endpoint.host,
            ...?refused.parameters,
          },
          rootException: refused,
          stack: stack,
        );
      }
      // Unreachable, refused, timed out: the textbook transient failure.
      // Nothing about the message is wrong, so nothing is gained by giving up.
      throw TomDeliveryException.transient(
        'messaging.webhook.unreachable',
        'Could not reach the webhook endpoint at ${endpoint.host}.',
        parameters: {'messageId': message.id, 'host': endpoint.host},
        rootException: error,
        stack: stack,
      );
    }
  }

  static const Set<String> _traceHeaders = {'traceparent', 'tracestate'};

  /// The guard's refusal inside [error] (its root exceptions), or `null`.
  static TomHttpResilienceException? _addressRefusal(Object? error) {
    for (var e = error, depth = 0; e != null && depth < 8; depth++) {
      if (e is TomHttpResilienceException &&
          e.key == 'http.client.address_refused') {
        return e;
      }
      e = e is TomException ? e.rootException : null;
    }
    return null;
  }

  Future<(int, String)> _exchange(
    Uri endpoint,
    TomMessage message,
    TomServerChannel channel,
    TomWebhookEndpointSecurity? security,
  ) async {
    final json = jsonEncode(message.toJson());
    final key = security?.encryptionKey;
    final body = key == null
        ? json
        : TomJwe.encrypt(
            json,
            key,
            keyId: security?.encryptionKeyId,
            contentType: 'application/json',
          );
    final type = key == null ? contentType : encryptedContentType;
    final signed = security?.signer?.headersFor(message.id, body) ?? const {};
    final call = channel.prepareCall(
      TomServerCallSpecs(
        'POST',
        endpoint,
        headers: {
          // The trace a queued message carries is the one its delivery
          // continues; the call itself propagates the delivery's own position,
          // so the receiver's span is a child of this call.
          for (final header in message.headers.entries)
            if (!_traceHeaders.contains(header.key.toLowerCase()))
              header.key: header.value,
          ...settings.headers,
          ...signed,
          TomHeader.contentType: type,
        },
        // The kernel call layer injects the *caller's* bearer token by default.
        // A subscribed endpoint has no idea what that is, and presenting it
        // would hand a user credential to a third party.
        includeBearerAuthentication: false,
      ),
    );
    call.send(
      TomServerCallLoad(stringBody: body, contentType: type, encoding: utf8),
    );
    // Order matters: reading the body consumes the stream, and the status is
    // only readable before that.
    final status = await call.getResponseStatusCode();
    return (status, await call.readAsString(utf8));
  }

  String? _truncated(String body) {
    if (body.isEmpty) return null;
    if (body.length <= settings.maxDetailChars) return body;
    return '${body.substring(0, settings.maxDetailChars)}…';
  }
}

/// The webhook transport's client factory: a resilient client connecting
/// through the installed proxy, checked by [guard] (or the installed guard).
class _GuardedClientFactory implements TomHttpClientAbstractFactory {
  _GuardedClientFactory(this.guard);

  final TomAddressGuard? guard;

  @override
  Client getClient() =>
      TomResilientClient(TomOutboundConnections.client(guard: guard));
}
