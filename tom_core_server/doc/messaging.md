# Messaging Module

The outbound message substrate: a channel-neutral message shape, a transport
contract, two real implementations — SMTP and an HTTP SMS gateway — stand-in
transports for tests and local runs, a durable outbox that queues delivery onto
the kernel's job scheduler, and a templating layer that composes every message
from resource keys so no user-facing string is written in Dart — and, for a
consumer of a message broker, an idempotent receiver (inbox) that processes a
message the broker delivers more than once exactly once; and, for a producer, the
bus relay, which queues a message for a `TomMessageBus` in the caller's database
transaction and publishes it once that transaction has committed.

Notification types, subscriptions and each user's channel choices are not
here: they are the [notifications module](notifications.md), a layer above this
one that turns a notification into one message per recipient and chosen channel
and hands each to the outbox. This module does not know that layer exists.

## Table of Contents

- [Overview](#overview)
- [Why Not Just Call a Mailer](#why-not-just-call-a-mailer)
- [The Message Shape](#the-message-shape)
  - [Message failure keys](#message-failure-keys)
- [Channels Are Open, Not an Enum](#channels-are-open-not-an-enum)
- [The One Distinction a Transport Must Get Right](#the-one-distinction-a-transport-must-get-right)
- [The Transport Contract](#the-transport-contract)
- [Routing](#routing)
- [Stand-In Transports](#stand-in-transports)
- [SMTP](#smtp)
  - [SMTP failure keys](#smtp-failure-keys)
- [SMS: One Gateway Shape, No Vendor Names](#sms-one-gateway-shape-no-vendor-names)
  - [Composing one](#composing-one)
  - [Segments, not characters](#segments-not-characters)
  - [Two layers of classification](#two-layers-of-classification)
  - [Describing a gateway](#describing-a-gateway)
  - [The list almost every answer is wrapped in](#the-list-almost-every-answer-is-wrapped-in)
  - [SMS failure keys](#sms-failure-keys)
- [Webhook: The Message Is the Payload](#webhook-the-message-is-the-payload)
  - [One endpoint per message](#one-endpoint-per-message)
  - [Headers, and who wins](#headers-and-who-wins)
  - [Signed deliveries](#signed-deliveries)
  - [Encrypted deliveries](#encrypted-deliveries)
  - [The address guard](#the-address-guard)
  - [Classification](#classification)
    - [Failure keys](#failure-keys)
- [Push: Two Vendors and a Mapping](#push-two-vendors-and-a-mapping)
  - [Wiring FCM and APNs](#wiring-fcm-and-apns)
  - [Credentials](#credentials)
  - [Classification, and the third outcome](#classification-and-the-third-outcome)
  - [HTTP/2](#http2)
  - [Why these two ship and no SMS vendor does](#why-these-two-ship-and-no-sms-vendor-does)
  - [Push failure keys](#push-failure-keys)
- [Delivery Reports: What Happened After Acceptance](#delivery-reports-what-happened-after-acceptance)
  - [Three pieces, and why they are separate](#three-pieces-and-why-they-are-separate)
  - [Wiring it](#wiring-it)
  - [Why an index rather than the job store](#why-an-index-rather-than-the-job-store)
  - [The correlation table](#the-correlation-table)
  - [Carrier presets](#carrier-presets)
  - [Acting on a failure: the suppression list](#acting-on-a-failure-the-suppression-list)
  - [The endpoint is public, and gated by a verifier](#the-endpoint-is-public-and-gated-by-a-verifier)
    - [A shared secret](#a-shared-secret)
    - [Twilio's request signature](#twilios-request-signature)
    - [Vonage's request signature](#vonages-request-signature)
    - [What a carrier is told](#what-a-carrier-is-told)
    - [Failure keys](#failure-keys-1)
- [Idempotent Receiver (Inbox)](#idempotent-receiver-inbox)
  - [Using it in a consumer](#using-it-in-a-consumer)
  - [Record, work, commit, then acknowledge](#record-work-commit-then-acknowledge)
  - [When something fails](#when-something-fails)
  - [The work must write to the inbox's data source](#the-work-must-write-to-the-inboxs-data-source)
  - [Concurrent deliveries](#concurrent-deliveries)
  - [Purging the records](#purging-the-records)
  - [Provisioning the table](#provisioning-the-table)
  - [The memory inbox](#the-memory-inbox)
  - [Broker-neutral by design](#broker-neutral-by-design)
  - [Inbox failure keys](#inbox-failure-keys)
- [Configuration and Secrets](#configuration-and-secrets)
- [The MIME Document](#the-mime-document)
- [Delivery Semantics: One Retry Mechanism](#delivery-semantics-one-retry-mechanism)
- [What "Queued" Guarantees](#what-queued-guarantees)
- [Queueing Inside a Transaction](#queueing-inside-a-transaction)
- [The Bus Relay](#the-bus-relay)
  - [Publishing in a transaction](#publishing-in-a-transaction)
  - [What the relay guarantees](#what-the-relay-guarantees)
  - [Trace and tenant](#trace-and-tenant)
  - [Bus relay failure keys](#bus-relay-failure-keys)
- [Failure Reporting](#failure-reporting)
- [Tracing](#tracing)
- [Wiring a Server](#wiring-a-server)
  - [The outbox and readiness](#the-outbox-and-readiness)
- [Messages per Tenant](#messages-per-tenant)
- [Application Email: A Template Key, Not a Body](#application-email-a-template-key-not-a-body)
  - [The three sub-keys](#the-three-sub-keys)
  - [Locale comes from the recipient, not the process](#locale-comes-from-the-recipient-not-the-process)
  - [Sentences a mail includes only sometimes](#sentences-a-mail-includes-only-sometimes)
    - [The message says which language it is in](#the-message-says-which-language-it-is-in)
  - [Lists a mail renders a variable number of](#lists-a-mail-renders-a-variable-number-of)
  - [A missing key fails before anything is queued](#a-missing-key-fails-before-anything-is-queued)
  - [Always through the outbox](#always-through-the-outbox)
  - [Email request failure keys](#email-request-failure-keys)
- [Application SMS: The Same Rule, Plus a Length](#application-sms-the-same-rule-plus-a-length)
  - [The shared base](#the-shared-base)
  - [Two caps, deliberately](#two-caps-deliberately)
  - [Addressing a principal](#addressing-a-principal)
  - [SMS request failure keys](#sms-request-failure-keys)
- [Application Push: Title and Body](#application-push-title-and-body)
  - [Push request failure keys](#push-request-failure-keys)
- [Verification](#verification)
- [Core Components](#core-components)
- [Not in This Framework](#not-in-this-framework)
  - [A templated service for webhook](#a-templated-service-for-webhook)
    - [One service per channel](#one-service-per-channel)
  - [Markup in templates](#markup-in-templates)
  - [DKIM signing](#dkim-signing)
    - [The seam is already there](#the-seam-is-already-there)
  - [Inbound mail](#inbound-mail)
- [Not Yet Implemented](#not-yet-implemented)
- [Dependencies](#dependencies)

---

## Overview

| Type | Kind | Purpose |
| --- | --- | --- |
| `TomMessage` | class | One composed message: sender, recipients, subject, bodies, attachments |
| `TomRecipient` / `TomRecipientKind` | class / enum | One addressee; primary, copied or blind-copied |
| `TomMessageBody` / `TomAttachment` | classes | A typed body part; a named binary part, optionally inline |
| `TomMessageChannel` | class | An open named value — `email`, `sms`, `push`, `webhook`, or yours |
| `TomMessageTransport` | abstract class | One delivery channel: one attempt at one message |
| `TomDeliveryReceipt` / `TomDeliveryOutcome` | class / enum | What became of an attempt, including partial delivery |
| `TomDeliveryException` / `TomPermanentDeliveryException` / `TomTransientDeliveryException` | abstract class / classes | A failure, classified transient or permanent |
| `TomMessageRouter` | class | Maps a channel to its transport, leaving suppressed addresses out |
| `TomMemoryMessageTransport` | class | Captures messages in memory; the test stand-in |
| `TomNoOpMessageTransport` | class | Accepts and discards; the local-run stand-in |
| `TomFileMessageTransport` | class | Writes each message to a `.eml` file |
| `TomSmtpTransport` / `TomSmtpSettings` / `TomSmtpSecurity` | classes / enum | Real delivery over SMTP |
| `TomSmtpConnection` / `TomSocketSmtpConnection` / `TomSmtpReply` | abstract class / classes | The wire, behind an interface so the protocol is testable |
| `TomSmsTransport` / `TomSmsGatewaySettings` / `TomSmsAuthScheme` | classes / enum | Real delivery over an HTTP SMS gateway |
| `TomSmsGatewayProtocol` / `TomFieldMappedSmsProtocol` | abstract class / class | The vendor mapping: field names in, status and error codes out |
| `TomSmsSubmission` / `TomSmsGatewayRequest` / `TomSmsGatewayAnswer` / `TomSmsBodyFormat` | classes / enum | The values a protocol maps between, so `encode` and `decode` stay pure |
| `TomSmsSegmentation` / `TomSmsEncoding` | class / enum | GSM 03.38 length arithmetic: the unit an SMS is actually billed in |
| `TomWebhookTransport` / `TomWebhookSettings` | classes | Real delivery over HTTP: the message's own JSON POSTed to the URL that addresses it, signed and encrypted per endpoint, only to public addresses |
| `TomWebhookSigner` / `TomWebhookEndpointSecurity` / `TomWebhookEndpointSecurityResolver` | class / class / typedef | The HMAC-SHA256 signature of a delivery (`x-tom-event-id`, `x-tom-timestamp`, `x-tom-signature`), verified under the current and the previous secret; an endpoint's signer and encryption key |
| `TomPushTransport` | class | Real delivery to device tokens through a push service |
| `TomPushProtocol` / `TomFcmPushProtocol` / `TomApnsPushProtocol` / `TomFieldMappedPushProtocol` | abstract class / classes | The service mapping: FCM and APNs written down, any other described by field paths |
| `TomPushCredential` / `TomFcmServiceAccountCredential` / `TomApnsProviderToken` / `TomStaticPushCredential` | abstract class / classes | The bearer token a service authenticates with, minted and refreshed |
| `TomPushExchange` / `TomHttp1PushExchange` / `TomHttp2PushExchange` | abstract class / classes | The wire, by HTTP version — APNs accepts only HTTP/2 |
| `TomPushSubmission` / `TomPushGatewayRequest` / `TomPushGatewayResponse` / `TomPushGatewayAnswer` | classes | The values a protocol maps between, so `encode` and `decode` stay pure |
| `TomDeliveryReport` / `TomDeliveryState` | class / enum | What a carrier says became of a message *after* accepting it |
| `TomDeliveryCorrelation` / `TomDeliveryReportStore` | class / abstract class | The `remoteId` → message index |
| `TomMemoryDeliveryReportStore` / `TomSqlDeliveryReportStore` / `TomDeliveryReportRow` | classes | That index in memory and in a table, and the row the driver hands back |
| `deliveryReportTable` / `deliveryReportTableDdl` / `defaultDeliveryReportTable` | functions / const String | The correlation table, declared once — the DDL, the statements and the convergence guard all derive from it |
| `TomDeliveryReportProtocol` / `TomFieldMappedDeliveryReportProtocol` / `TomDeliveryCallback` | abstract class / class / class | The carrier's callback shape, described rather than coded |
| `TomDeliveryReportService` / `TomDeliveryReportServer` / `TomDeliveryReportEndpoint` | abstract class / classes | The inbound `POST`/`GET /messaging/delivery-report` route and what answers it |
| `TomDeliveryCallbackVerifier` / `TomDeliveryCallbackRequest` / `tomConstantTimeEquals` | abstract class / class / function | What gates that route: whether a callback comes from the carrier |
| `TomSharedSecretCallbackVerifier` / `TomTwilioCallbackVerifier` / `TomVonageCallbackVerifier` / `TomVonageSignatureMethod` | classes / enum | The three gates: a shared secret in a header, Twilio's and Vonage's request signatures |
| `TomSuppressionList` / `TomSuppressedAddress` | abstract class / class | The addresses a failure report suppresses and no message is sent to, and why each is there |
| `TomMemorySuppressionList` / `TomSqlSuppressionList` / `TomSuppressionRow` | classes | That list in memory and in a table, and the row the driver hands back |
| `suppressionTable` / `suppressionTableDdl` / `defaultSuppressionTable` | functions / const String | The suppression table, declared once |
| `tomSuppressedDetail` | function | The detail of a receipt whose every recipient was suppressed |
| `TomInbox` / `TomInboxOutcome` | abstract class / enum | The idempotent receiver: records a message and runs the consumer's work in one transaction, acknowledges after the commit, and skips a message already processed |
| `TomMemoryInbox` / `TomSqlInbox` / `TomInboxRow` | classes | That inbox in memory and in a table, and the row the driver hands back |
| `inboxTable` / `inboxTableDdl` / `defaultInboxTable` | functions / const String | The inbox table, declared once |
| `TomInboxException` | class | An inbox argument that cannot be used |
| `TomMimeEncoder` | class | Renders a `TomMessage` as an RFC 5322 / MIME document |
| `tomVendorValueAt` | function | The dotted-path reader both vendor mappings share; a numeric segment indexes a list |
| `TomMessageOutbox` | class | The durable send queue in front of a router |
| `TomBusRelay` / `tomBusRelayJobName` | class / const String | The transactional outbox for a `TomMessageBus`: a publish queued on a job store in the caller's transaction, published to the bus after the commit |
| `TomTemplatedMessageService` | abstract class | The rule every channel shares: a message is a template key plus parameters |
| `TomEmailRequest` | class | What to send and to whom: a template key and parameters, never a subject or body |
| `TomEmailService` | class | Renders a template in the recipient's locale and queues it on the outbox |
| `TomSmsRequest` / `TomSmsService` | classes | The same, for SMS — plus the segment budget email does not have |
| `TomPushRequest` / `TomPushService` | classes | The same, for push — a title and a body, plus a data map for the app |
| `TomMessagingException` | class | The module's base error |

## Why Not Just Call a Mailer

Sending mail synchronously inside a request ties that request's latency to a
mail server's mood, and loses the message when either end restarts. Both
failures are invisible in development — a local relay answers in a millisecond
and never restarts mid-request — and both are routine in production.

So the module separates three things a single `sendMail()` call conflates:

1. **Composition** — what the message *is* (`TomMessage`). Independent of how it
   travels.
2. **Delivery** — one attempt over one protocol (`TomMessageTransport`).
   Independent of whether it should be retried.
3. **Semantics** — durability, retry, backoff, failure reporting
   (`TomMessageOutbox`, on the kernel's scheduler). Independent of the protocol.

Each is testable alone, which is why the entire suite runs without a socket.

## The Message Shape

```dart
final message = TomMessage.email(
  from: TomRecipient('build@example.com', displayName: 'Build Robot'),
  to: [TomRecipient('ada@example.com')],
  subject: 'Nightly build failed',
  text: 'The 03:00 build failed on step 4.',
  html: '<p>The 03:00 build failed on <b>step 4</b>.</p>',
);
```

Notes on the shape, each of which is a decision rather than an accident:

- **Two factories, one type.** `TomMessage.email` is shown above;
  [`TomMessage.sms`](#composing-one) composes the other channel. They differ in
  what they *accept* — a subject and two bodies against one text and a sender id
  — and not at all in what they produce, which is why one transport contract and
  one outbox carry both.
- **`TomRecipient.address`, not `emailAddress`.** For SMS it is a phone number,
  for push a device token, for a webhook a URL. Naming the field after the one
  channel that happens to use `@` is how a transport-neutral type stops being
  one.
- **Bodies are ordered least-preferred first**, matching MIME's
  `multipart/alternative` convention, so `bodies.last` — exposed as
  `preferredBody` — is what a capable client shows.
- **An unaddressed message is rejected at composition**, not at delivery. The
  caller who forgot the recipient is on the stack now; minutes later, on a retry
  in another isolate, they are not.
- **`id` is generated when omitted.** It is the correlation key in logs,
  receipts and the queue — see [idempotence](#what-queued-guarantees).
- **`headers` and `metadata` are unmodifiable once composed.** A message that
  can be edited after being queued is a message whose retry does not resend what
  the first attempt sent.
- **The envelope includes Bcc; the document does not.** `envelopeAddresses`
  returns every addressee including blind copies, because that is what a
  transport delivers to. `TomMimeEncoder` writes no `Bcc:` header at all —
  naming blind copies in the document is what makes a blind copy not blind.

### Message failure keys

Each is a `TomMessagingException` thrown by the constructor, so the caller that
composed the value is the one on the stack. None of them is a delivery failure,
and none ever reaches the outbox.

| Key | Raised when |
| --- | --- |
| `messaging.message.unaddressed` | A `TomMessage` is built with an empty `recipients` list. Carries `messageId` |
| `messaging.recipient.empty` | A `TomRecipient` address is empty or only whitespace |
| `messaging.attachment.unnamed` | A `TomAttachment` file name is empty or only whitespace |

## Channels Are Open, Not an Enum

`TomMessageChannel` is a value class with constants, not an enum:

```dart
const slack = TomMessageChannel('slack');
```

An enum would mean that a deployment with an internal channel has to patch the
framework to name it. The four the framework itself anticipates —
`email`, `sms`, `push`, `webhook` — are constants and are listed in
`TomMessageChannel.standard`, and each has a transport here; anything else is
equally valid and routes the same way.

## The One Distinction a Transport Must Get Right

Delivery fails in two fundamentally different ways, and conflating them is the
classic mailer bug:

| | Meaning | Correct response |
| --- | --- | --- |
| **Transient** | The far side is down, the connection dropped, the server said "try later" (SMTP `4xx`) | Retry — it is the *only* correct response |
| **Permanent** | The address does not exist, the credential was rejected, the message was refused (SMTP `5xx`) | Do not retry — it will fail identically, wasting the budget and delaying a report the caller could act on now |

Two properties make this decision load-bearing rather than advisory:

1. **The transport makes the call**, because only the transport can read the far
   side's answer. `TomDeliveryException.permanent(...)` and `.transient(...)`
   return `TomPermanentDeliveryException` and `TomTransientDeliveryException`
   respectively, so the classification is visible in the type and `on ... catch`
   reads the same on both sides.
2. **A permanent failure mixes in the kernel's `TomPermanentFailure`**, which
   `TomScheduler` already honours. The judgement is made once, at the point
   where the evidence is, and nothing downstream re-derives it.
3. **`isPermanent` reads that marker rather than storing the answer beside it.**
   This is what makes the first two points a guarantee instead of a convention.
   While the flag was a separate constructor parameter, a failure could describe
   itself as permanent and carry no marker — its `toString` said `(permanent)`
   and the scheduler retried it forever. `TomDeliveryException` is abstract and
   takes no classification argument, so mixing in `TomPermanentFailure` is now
   the only way to be permanent, and there is nothing left to contradict.

A transport that needs to carry vendor-specific data may subclass
`TomDeliveryException` directly; mixing in `TomPermanentFailure` is what makes
such a subclass permanent. Because retryability is the *absence* of the marker
rather than membership of one class, code deciding whether to retry should ask
`isPermanent` rather than test for `TomTransientDeliveryException`.

The default is *transient*. An unrecognised error is retried, because retrying a
permanent failure costs a few wasted attempts whereas dropping a transient one
loses the message.

## The Transport Contract

```dart
abstract class TomMessageTransport {
  TomMessageChannel get channel;
  Future<TomDeliveryReceipt> send(TomMessage message);

  bool get supportsCopies => false;        // Cc / Bcc
  bool get supportsAttachments => false;
  Future<void> close() async {}
  void checkSupported(TomMessage message) { ... }
}
```

A bare declaration above is abstract — a transport must supply it. A member
shown with a body is inherited working, and only the first two are bare: a
transport declares its channel and sends. Everything else has an answer already.

The two `supports…` defaults are `false` on purpose. A transport that has not
thought about attachments is a transport that cannot carry them, and the safe
answer is the one that makes `checkSupported` refuse rather than the one that
lets a message through untested.

A transport does **one attempt at one message** and reports what happened. It
does not retry, does not queue, and does not decide whether to send. That is
precisely what makes `TomMemoryMessageTransport` a complete stand-in for
`TomSmtpTransport`: there is nothing else in the interface to fake.

`checkSupported(message)` raises a *permanent* failure when a message asks for
something the channel cannot do — a wrong channel, attachments on a transport
without them, or copies on one without them. Copies fail rather than degrade:
delivering the Cc list as primary recipients would disclose the recipients to
each other, which is a privacy incident, not a fallback.

Failures are **thrown**, not returned as a failed receipt, so a caller who
ignores the return value cannot silently drop mail.

## Routing

```dart
final router = TomMessageRouter([
  TomSmtpTransport(settings),
  TomNoOpMessageTransport(channel: TomMessageChannel.sms),
]);
```

One transport per channel; registering again replaces. An **unrouted channel is
a permanent failure** — no amount of retrying adds a transport, and a deployment
that named a channel it did not wire up needs to hear about it on the first
attempt rather than after the retry budget runs out.

`TomMessageRouter.send` is `async` deliberately, so that failure arrives on the
returned future rather than being thrown synchronously out of the call. A caller
who handles failures the way a future-returning API invites — `.catchError`, or
`await` inside a `try` — would otherwise miss the one failure most likely in a
half-configured deployment.

A router given a `TomSuppressionList` (`TomMessageRouter(transports,
suppressions)`, or the `suppressions` field) consults it on every send and
leaves suppressed recipients out: see
[Acting on a failure](#acting-on-a-failure-the-suppression-list).

## Stand-In Transports

Three, because "no mail server" means three different things:

| Transport | Outcome | For |
| --- | --- | --- |
| `TomMemoryMessageTransport` | `delivered` | Tests. Captures `sent` and `receipts`; `failNext` (thrown first, consumed on use) and `failAlways` (every message after it) inject classified failures |
| `TomNoOpMessageTransport` | `discarded` | Local runs and CI. Accepts everything, sends nothing |
| `TomFileMessageTransport` | `delivered` | Local development where you want to *read* the result: writes `<stamp>_<id>.eml` |

`TomNoOpMessageTransport` reports `discarded` rather than `delivered` because
the receipt must not claim something that did not happen — an operator reading a
receipt trail should be able to tell a real delivery from a stand-in.

This is what makes a spec that names `email` exercisable without a mail server.

## SMTP

`TomSmtpTransport` implements the protocol directly over `dart:io` sockets
rather than wrapping a mailer package. Owning the conversation is what lets the
transient/permanent classification live in one documented place, keyed off the
reply codes the protocol already defines.

The conversation, in order:

```text
  220 greeting  →  EHLO (falling back to HELO)
  →  STARTTLS + re-greet, when configured
  →  AUTH PLAIN or LOGIN, when credentials are configured
  →  MAIL FROM  →  RCPT TO (one per recipient, collecting refusals)
  →  DATA / 354  →  the MIME document  →  250
  →  QUIT
```

Details worth knowing:

- **Recipient refusals are collected, not fatal.** One dead address in a
  distribution list must not cost the other four their mail. The receipt carries
  `rejectedRecipients` and `isPartial`. *Every* address refused is a permanent
  failure — there is nobody left to deliver to.
- **A `4xx` on a recipient defers the whole message**, because retrying it later
  is exactly what the server asked for.
- **A required STARTTLS that the relay does not offer is permanent.** Silently
  continuing in the clear would send the password in the clear.
- **A rejected credential names `smtpPassword`** in the failure, because the
  operator's next action is to fix a setting, and the setting should be named.
- **The relay is relied on for DKIM.** The document goes to the socket exactly
  as the encoder produced it, unsigned. A deployment sending directly to
  destination MX hosts must sign it — the `encoder:` argument is where — and
  nothing here can tell it that it did not, because unsigned mail is accepted
  and then filed as spam. See
  [DKIM signing](#dkim-signing).
- **`QUIT` and `close` are best-effort, but not silent.** A failure while
  hanging up does not undo a delivery the server already accepted — reporting
  one would produce a *duplicate* on the retry — so it is written to the debug
  log with the stage that produced it (`QUIT after delivery`, `connection
  close`, `socket teardown`) rather than raised. The close is best-effort for
  *any* `TomSmtpConnection`, not only the socket one: `send` hangs up in a
  `finally`, where an exception would replace whatever the conversation
  produced. A relay that consistently errors on `QUIT`, or a TLS socket that
  never shuts down cleanly, is otherwise invisible short of a packet capture.

The protocol runs against the `TomSmtpConnection` interface, and the transport
takes an injectable `connect` function. That is how `test/messaging_test.dart`
asserts the branches that matter most — a relay that does not offer STARTTLS, a
rejected credential, one dead address, a `4xx` deferral — which are precisely
the ones a real relay will not produce on demand.

### SMTP failure keys

The two settings keys are `TomMessagingException`s thrown when
`TomSmtpSettings` is constructed, so a misconfigured deployment fails at
startup. Every other key is a `TomDeliveryException` from `send`, classified
as the outbox reads it: a permanent one is discarded, a transient one is
retried.

| Key | Classification | Raised when |
| --- | --- | --- |
| `messaging.smtp.no_host` | — | `TomSmtpSettings` is built with an empty host |
| `messaging.smtp.no_password` | — | A `username` is configured without a password, or with an empty one |
| `messaging.smtp.no_sender` | permanent | The message has no `from` and the settings have no `defaultFrom` (`smtpFromAddress`) |
| `messaging.smtp.unreachable` | transient | Opening the connection failed — refused, DNS, timeout, or the handshake of an implicit-TLS (`tls`) connection. A failed `STARTTLS` upgrade is not wrapped and surfaces as the socket's own error |
| `messaging.smtp.connection_closed` | transient | The server closed the connection in the middle of a reply |
| `messaging.smtp.timeout` | transient | The server sent no reply, or did not complete the `STARTTLS` handshake, within `timeout` (`waitingFor` names which) |
| `messaging.smtp.no_starttls` | permanent | `security` is `startTls` and the server's `EHLO` does not offer `STARTTLS` |
| `messaging.smtp.no_supported_auth` | permanent | Credentials are configured and the server offers `AUTH`, but neither `PLAIN` nor `LOGIN` |
| `messaging.smtp.auth_failed` | permanent | The server did not accept the credential with a `2xx`. The message names `smtpPassword`, and `statusCode` carries the reply code |
| `messaging.smtp.all_recipients_rejected` | permanent | Every envelope address, `Bcc` included, got a `5xx` to `RCPT TO`. Some but not all refused is a partial receipt instead, with `rejectedRecipients` |
| `messaging.smtp.rejected` | permanent | Any other stage — greeting, `HELO`, `STARTTLS`, an `AUTH LOGIN` step, `MAIL FROM`, `DATA`, the body — got an unexpected `5xx`. Parameters carry the `stage` and `code` |
| `messaging.smtp.deferred` | transient | The same stages, or a `RCPT TO`, got an unexpected reply below `500` — a `4xx` in practice |

## SMS: One Gateway Shape, No Vendor Names

`TomSmsTransport` is the second implementation of `TomMessageTransport`, and
writing it was the first real test of whether that contract was channel-agnostic
or merely email-shaped. **It held.** Nothing in `TomMessage`,
`TomDeliveryReceipt` or `TomMessageTransport` had to change:

| What SMS needed | What was already there |
| --- | --- |
| a phone number instead of an address | `TomRecipient.address`, documented from the start as "for SMS it is a phone number" |
| a sender that is an id, not an addressee | `TomMessage.metadata`, whose documented example was "an SMS sender id" |
| one text body, no MIME | `TomMessageBody.text` and `TomMessage.textBody` |
| no copies, no attachments | `supportsCopies` / `supportsAttachments` already default to `false`, and `checkSupported` already refuses both permanently |

There is no `TomSmsConnection` interface as there is for SMTP, because SMS has
no protocol — every gateway is an HTTP API of its own invention. The transport
speaks HTTP through the kernel's `TomServerChannel` / `TomServerCall` layer and
puts the vendor's vocabulary behind a `TomSmsGatewayProtocol`.

**One message, one number.** The carrier answers each submission with an id
of its own, which the outbox indexes delivery reports by, and a transient
refusal retries the message — so a message naming two numbers would index one
id and, retried, send (and bill) the first number again. The transport
therefore refuses a message naming more than one number
(`messaging.sms.not_one_recipient`, permanent), as the webhook transport refuses
a second endpoint, and `TomSmsService` turns a request to several numbers into
one message per number (`renderEach`). Each is queued, retried and correlated on
its own: one dead number fails its own message and costs the others nothing.
The same holds for push, one message per device token.

### Composing one

`TomMessage.sms` is the entry point for the whole SMS composition path —
`TomSmsService.render` builds every application SMS through it, and a caller
sending one directly uses the same factory:

```dart
final message = TomMessage.sms(
  to: [TomRecipient('+441234567890')],
  text: 'Your code is 402913. It expires in 5m.',
  senderId: 'ACME',
);
```

It takes no `subject`, no `html` and no `attachments`, because none of them
survive the trip: the factory composes exactly one text body, which is what
`TomSmsTransport` reads through `textBody`. Offering the fields and dropping
them later would put the discovery at delivery time, in another isolate, long
after the caller who supplied them has gone.

`senderId` is a parameter rather than a `from` recipient, and lands in
`metadata` — the row above is the whole reason. A short code is not an
addressee: nobody replies to one, so modelling it as a `TomRecipient` would
offer a `displayName` and a `TomRecipientKind` that mean nothing on this
channel. An empty or omitted `senderId` adds no entry at all, so a gateway
protocol that maps the key sees its absence rather than a blank.

### Segments, not characters

An SMS is billed per *segment*, and `text.length` is the wrong number in three
separate ways. `TomSmsSegmentation.of(text)` computes the right one:

| Rule | Effect |
| --- | --- |
| one character outside GSM 03.38 moves the **whole message** to UCS-2 | capacity drops from 160 to 70 |
| ten GSM characters — `^ { } \ [ ~ ] \| `, form feed and `€` — live in an escape table | they cost **two** units each |
| a message that does not fit one part spends seven bits per part on a concatenation header | capacity drops to 153 (GSM) or 67 (UCS-2) *per part* |

The third rule is the counter-intuitive one: the 161st character does not add
one character to a second segment, it adds *eight* — the message is repacked
into 153-unit parts. And because a character never straddles a boundary, the
packing is a greedy walk rather than a division.

This is why a `${firstname}` that arrives as `Zoë` can triple the cost of every
message a template sends, and why nothing in a green test run would say so.

### Two layers of classification

The transport's one job is deciding whether a failure is worth repeating, and
SMS makes that harder than SMTP because a gateway answers on two levels that
routinely disagree — an HTTP `200 OK` carrying `{"status":"failed","code":21211}`
is an accepted *request* and a refused *message*.

| Layer | Owner | Rule |
| --- | --- | --- |
| HTTP status | `TomDeliveryException.isTransientHttpStatus` | `408`, `425`, `429` and `5xx` are transient; every other non-`2xx` is permanent |
| provider payload | the deployment's `TomSmsGatewayProtocol` | named codes are classified explicitly; an unrecognised code returns `null` and defers to the layer above |

`TomSmsGatewayAnswer.isPermanent` is deliberately **three-valued**. A protocol
forced to choose for an unknown code would either guess *permanent* and turn a
rate limit into a lost message, or guess *transient* and spend the retry budget
on an invalid number.

Two more decisions worth knowing:

- **A transient answer stops the pass** rather than continuing down the
  recipient list. A rate limit or an outage applies to the account, not to one
  number; continuing would burn the remaining recipients on the same refusal,
  and the retry would then deliver twice to the ones that had already gone.
- **Over the segment cap is permanent, and never reaches the gateway.** The
  text will not be shorter on a retry, and the alternative — send it anyway —
  is a bill.

### Describing a gateway

`TomFieldMappedSmsProtocol` describes a gateway in configuration rather than in
a subclass: which fields carry the number, the sender and the text; whether the
body is form-encoded or JSON; where in the response the status, the id and the
error code live; and which error codes are final.

```dart
final settings = TomSmsGatewaySettings.fromConfiguration(config); // null ⇒ no SMS
router.register(settings == null
    ? const TomNoOpMessageTransport(channel: TomMessageChannel.sms)
    : TomSmsTransport(
        settings,
        const TomFieldMappedSmsProtocol(
          format: TomSmsBodyFormat.form,
          toField: 'To',
          fromField: 'From',
          textField: 'Body',
          requiresSender: true,
          statusPath: 'status',
          acceptedStatuses: {'queued', 'accepted', 'sending', 'sent'},
          remoteIdPath: 'sid',
          errorCodePath: 'code',
          errorMessagePath: 'message',
          permanentErrorCodes: {'21211', '21610', '21614'},
          transientErrorCodes: {'20429', '30001'},
        ),
      ));
```

**No vendor preset ships as library API.** There is no `TomTwilioProtocol`, no
`TomVonageProtocol`. A preset in the framework is a vendor's API frozen into a
release: when the vendor renames a field the constant becomes wrong, and a wrong
constant is *harder* to route around than one that was never there — a
deployment has to notice it is wrong, decide the framework is at fault rather
than its own configuration, and then write the mapping by hand having been told
by the preset's existence that it did not need to.

What a preset actually answers is the need for **a worked mapping to copy**, and
`example/messaging/sms_gateway_presets.dart` answers that without the staleness
problem: a stale example is obviously the reader's to update, and stale library
API is not. It carries mappings for Twilio, Vonage and MessageBird, each with a
sample answer in that vendor's documented shape and an assertion that the
mapping decodes it — so a reader updating for a new API version updates the
sample and is told whether the mapping still reads it. What the example does
*not* claim is verification against a live account; this repository cannot do
that, and saying so is the difference between a worked example and the guess the
paragraph above declines to ship.

### The list almost every answer is wrapped in

Two of those three vendors answer inside a **list**, because their submission
APIs take a list of recipients and answer per recipient:

```json
{"messages": [{"message-id": "0A00…", "status": "0"}]}
{"recipients": {"totalSentCount": 1, "items": [{"status": "sent"}]}}
```

So a dotted path may contain a **numeric segment**, which indexes a list:
`messages.0.status`, `recipients.items.0.status`. Infobip, Plivo and ClickSend
have the same shape. Twilio is the outlier — one message per call, a flat object
— and a map-only path reader would express Twilio and none of the others, which
is not what "expresses the common gateways" is worth saying about.

`tomVendorValueAt` is that reader, and both vendor mappings share it: a
delivery-report protocol and a submission protocol are the same idea pointed in
opposite directions, and a deployment reading the two side by side has every
reason to expect `a.b.0.c` to mean the same thing to both.

The transport takes an injectable `openChannel`, the seam `TomSmtpTransport`
provides with `connect`. That is how `test/sms_transport_test.dart` asserts a
`429`, a `401`, a provider failure code on a `200`, a socket failure, a gateway
that never answers, a dead number, and — through `TomSmsService` and the
outbox — a request to two numbers whose second meets a rate limit once and is
retried alone, its carrier id then matching a delivery report — none of which a
real gateway produces on demand.

### SMS failure keys

The first two are `TomMessagingException`s thrown while the gateway settings are
built — by the `TomSmsGatewaySettings` constructor, or by `fromConfiguration`
when `smsEndpoint` does not parse — so they fail at startup. The rest are
`TomDeliveryException`s from `send`.

| Key | Classification | Raised when |
| --- | --- | --- |
| `messaging.sms.bad_endpoint` | — | The endpoint is not an `http` or `https` URL, or `smsEndpoint` is not a URL at all |
| `messaging.sms.incomplete_credential` | — | `authScheme` is `basic` and either `apiKey` or `apiSecret` is missing |
| `messaging.sms.no_text` | permanent | The message has no text body, or an empty one |
| `messaging.sms.no_sender` | permanent | The protocol requires a sender and neither the message's sender-id metadata nor `smsSenderId` provides one |
| `messaging.sms.too_long` | permanent | The text needs more segments than `smsMaxSegments` allows. Never sent to the gateway; carries `segments`, `maxSegments` and `encoding`. The template service raises the same key earlier, against its own cap — see [SMS request failure keys](#sms-request-failure-keys) |
| `messaging.sms.not_one_recipient` | permanent | The message names more or fewer than one number. `TomSmsService` sends one message per number |
| `messaging.sms.gateway_deferred` | transient | The gateway refused the number in a way that may pass on a retry: the provider code classifies it as transient, or it is unclassified and the HTTP status is `408`, `425`, `429` or `5xx` |
| `messaging.sms.unreachable` | transient | The HTTP call failed or did not answer within `timeout` |
| `messaging.sms.all_recipients_rejected` | permanent | The number was refused permanently |

## Webhook: The Message Is the Payload

`TomWebhookTransport` POSTs `TomMessage.toJson()` to the URL in the message's
recipient address, as `application/json`. That is the whole protocol — there is
no vendor between the framework and the far side, so there is nothing to map.

```dart
router.register(
  TomWebhookTransport(
    settings: TomWebhookSettings(
      timeout: const Duration(seconds: 10),
      headers: {'X-Api-Key': config.webhookKey},
    ),
  ),
);

await outbox.send(
  TomMessage(
    channel: TomMessageChannel.webhook,
    recipients: [TomRecipient('https://hooks.example.com/orders')],
    bodies: [TomMessageBody.text('{"order":42}')],
    headers: {'X-Event': 'order.created'},
  ),
);
```

The body is the message's own representation rather than a shape invented here,
which is what keeps a delivered webhook and a queued message from drifting
apart: the outbox already round-trips exactly that JSON.

### One endpoint per message

**A message addressing two URLs is refused, permanently.** The outbox retries a
*message*, not a recipient, so a POST that succeeded at one endpoint and failed
at another would be re-sent to both — and a webhook is not idempotent, so the
far side would process it twice. Fan-out is expressed as two messages, which
the outbox then retries independently and correctly.

That constraint comes from the channel rather than from this implementation.
SMTP hands one submission to a server that owns the per-recipient outcome and
reports it back, which is what `TomDeliveryReceipt.rejectedRecipients` is for;
HTTP has no such server.

An address that is not an `http`/`https` URL is refused the same way, and for
the same reason: neither becomes deliverable by being tried again.

### Headers, and who wins

The call carries `TomMessage.headers` — which is what that field's
documentation always said it was for — and then `TomWebhookSettings.headers`
on top. **The deployment's win.** The settings carry the credential; a message
is composed by application code, and letting it overwrite one would let it strip
the authentication off a call, which is not a decision a message gets to make.

No bearer token is attached. The kernel's call layer injects the caller's by
default, and a subscribed endpoint has no idea what that is — presenting it
would hand a user credential to a third party.

The message's `traceparent` and `tracestate` headers are the one exception to
"the message's headers are carried": they name the trace the delivery
continues (see [Tracing](#tracing)), and the call propagates its own client
span instead, so the receiver's span is a child of the call that reached it.

### Signed deliveries

An endpoint may have a signing secret. The transport asks
`endpointSecurity(endpoint, message)` — the deployment's store of
subscriptions — for each delivery's `TomWebhookEndpointSecurity`; with a
`signer` the delivery carries three headers:

| Header | Content |
| --- | --- |
| `x-tom-event-id` | the event's id: the message id, the same on every retry |
| `x-tom-timestamp` | when this attempt was sent, in seconds since the epoch |
| `x-tom-signature` | `sha256=` and the hex HMAC-SHA256 of `<event id>.<timestamp>.<body>` with the endpoint's secret |

They are set last, over any header of the message or the settings: a message
cannot forge a signature. A receiver verifies with `TomWebhookSigner.verify`,
which accepts the current and the previous secret — two secrets are valid
while a rotation runs, so a delivery signed just before it is not refused —
and refuses a delivery whose timestamp lies more than five minutes from its
clock (`messaging.webhook.timestamp_stale`), so a captured one cannot be
replayed:

```dart
final transport = TomWebhookTransport(
  endpointSecurity: (endpoint, message) async {
    final subscription = await subscriptions.byUrl(endpoint);
    return TomWebhookEndpointSecurity(
      signer: TomWebhookSigner(subscription.secret),
    );
  },
);

// The receiver, during a rotation:
final signer = TomWebhookSigner(newSecret, previousSecret: oldSecret);
final eventId = signer.verify(request.headers, body); // throws when not signed
```

The item-authorization webhook (`TomItemAuthorizationWebhook`, cache module)
is verified with the same signer: one signature scheme for every Tom webhook.

### Encrypted deliveries

With an `encryptionKey` — the receiver's RSA public key, 2048 bits at least —
the body is a compact JWE (`RSA-OAEP-256`, `A256GCM`, `cty:
application/json`, the `kid` from `encryptionKeyId`) of the JSON, sent as
`application/jose`. The signature is computed over the JWE, so a receiver
verifies the delivery before it decrypts it (`TomJwe.decrypt` with its private
key, or any JOSE library).

### The address guard

A webhook's URL comes from a tenant, so the transport connects only to public
addresses. `TomWebhookSettings.addressGuard` — a `TomAddressGuard` by default
(kernel, `tom_core_kernel_io.dart`) — resolves the host, refuses it when any
address it resolves to is loopback, private, link-local, unique-local,
unspecified, multicast or a cloud metadata service, and connects to the checked
address; every redirect opens a connection of its own and is checked the same
way. A refused address is a permanent failure,
`messaging.webhook.address_refused`: trying again reaches the same address.

A receiver on the deployment's own network is let through with an allow list
(`addressGuard: TomAddressGuard(allow: ['10.20.0.0/16'])`), or the guard is
dropped with `guardAddresses: false`, after which the server's installed guard
(`httpClient.addressGuard`), if any, applies. The forward proxy of
`httpClient.proxy` applies to deliveries as to every framework call.

### Classification

One layer: the HTTP status, through
`TomDeliveryException.isTransientHttpStatus`. There is no second, payload-level
layer of the kind SMS needs — an SMS gateway answers for a *carrier* and can
accept a request while refusing a message, whereas a webhook endpoint answers
for itself.

The endpoint's answer is kept on the receipt as `detail`, truncated to
`TomWebhookSettings.maxDetailChars` (512 by default): the body is a stranger's
and the receipt is logged.

#### Failure keys

| Key | Classification | Raised when |
| --- | --- | --- |
| `messaging.webhook.not_one_endpoint` | permanent | The message names more or fewer than one recipient |
| `messaging.webhook.bad_endpoint` | permanent | The address is not an `http` or `https` URL |
| `messaging.webhook.rejected` | permanent | The endpoint answered a non-`2xx` status that a retry cannot change |
| `messaging.webhook.refused` | transient | The endpoint answered `408`, `425`, `429` or `5xx` |
| `messaging.webhook.unreachable` | transient | The call failed or the endpoint did not answer within the timeout |
| `messaging.webhook.address_refused` | permanent | The endpoint resolves to an address the guard refuses (`reason`: `loopback`, `private`, `metadata`, ...) |
| `messaging.webhook.signature_invalid` | — | `TomWebhookSigner.verify`: a delivery not signed with the current or the previous secret; a `TomMessagingException` on the receiving side |
| `messaging.webhook.timestamp_stale` | — | `TomWebhookSigner.verify`: a delivery sent more than the tolerance (five minutes) away from the receiver's clock |
| `messaging.webhook.secret_empty` | — | `TomWebhookSigner` was built with an empty secret |
| `messaging.webhook.bad_detail_cap` | — | `TomWebhookSettings` was built with a negative `maxDetailChars`; a `TomMessagingException` at construction, not a delivery failure |

## Push: Two Vendors and a Mapping

`TomPushTransport` delivers `TomMessageChannel.push` to device tokens. It has
the SMS transport's shape: the transport owns what every push service has in
common, and a `TomPushProtocol` owns the vendor's vocabulary — the URL, where
the token, title and body go, and which error codes mean what.

| What push needed | What was already there |
| --- | --- |
| a device token instead of an address | `TomRecipient.address`, documented from the start as "for push a device token" |
| a title | `TomMessage.subject`, which `TomMessage.push` fills |
| key/value data for the app | `TomMessage.metadata`, under `pushData` |
| no copies, no attachments | `checkSupported` refuses both permanently, as for SMS |

```dart
final message = TomMessage.push(
  to: [TomRecipient(deviceToken)],
  title: 'New task',
  body: 'Alpha is yours.',
  data: {'taskId': '42'},
);
```

One request per device token, for the reason SMS sends one per number: one
uninstalled app must not cost the user's other devices their notification.

### Wiring FCM and APNs

Two push services reach nearly every device there is, so both ship as
protocols:

```dart
final fcmCredential = TomFcmServiceAccountCredential.fromJson(keyFileText);
router.register(TomPushTransport(
  TomFcmPushProtocol(projectId: fcmCredential.projectId!),
  credential: fcmCredential,
));
```

```dart
router.register(TomPushTransport(
  const TomApnsPushProtocol(topic: 'com.example.app'), // the bundle id
  credential: TomApnsProviderToken(
    teamId: appleTeamId,
    keyId: appleKeyId,
    privateKeyPem: p8KeyText,
  ),
));
```

One router holds one transport per channel, so a deployment with both kinds of
device registers whichever serves the most and reaches the other through FCM —
which delivers to iOS devices too — or registers a second transport under a
channel of its own naming, `TomMessageChannel('push-apns')`.

| Protocol | Request | Reads |
| --- | --- | --- |
| `TomFcmPushProtocol` | `POST /v1/projects/<projectId>/messages:send`, body `{"message": {"token", "notification": {"title", "body"}, "data"}}` | the `errorCode` of the `FcmError` entry in `error.details`, else `error.status`; the message `name` as the remote id |
| `TomApnsPushProtocol` | `POST /3/device/<token>` over HTTP/2, headers `apns-topic`, `apns-push-type`, `apns-priority`, body `{"aps": {"alert": {"title", "body"}}}` with the data keys beside `aps` | the body's `reason`; the `apns-id` header as the remote id |
| `TomFieldMappedPushProtocol` | `endpoint` (a `{token}` in it is replaced by the token), dotted `tokenField` / `titleField` / `bodyField` / `dataField`, constant `extraFields` | `statusPath` / `acceptedStatuses`, `remoteIdPath`, `errorCodePath`, `errorMessagePath`, and three code sets |

`TomApnsPushProtocol(sandbox: true)` sends to the development environment.

### Credentials

A `TomPushCredential` answers the current bearer token and can be told to
forget it.

- **`TomFcmServiceAccountCredential`** signs an RS256 assertion with the
  service account's key, exchanges it at the token endpoint for an access
  token, and reuses that token until five minutes before the expiry the
  endpoint states. `fromJson` reads the key file Google issues. The grant is
  `tom_core_cloud_credentials`' `TomGoogleServiceAccountCredential` for FCM's
  scope; this class sends its token request through the transport's exchange
  and turns its failures into the transport's: an unreachable token endpoint
  is a transient `messaging.push.credential_unavailable`, a refused grant a
  permanent `messaging.push.credential_refused`.
- **`TomApnsProviderToken`** signs an ES256 token with the `.p8` key, carrying
  the Team ID as issuer and the Key ID in the header. It reuses one token for
  fifty minutes: Apple rejects a token older than an hour and one replaced more
  often than every twenty minutes.
- **`TomStaticPushCredential`** wraps a token the deployment already has.

Both key types are parsed when the credential is built, so a damaged key fails
at startup.

### Classification, and the third outcome

The SMS rule, in two layers: the protocol classifies the vendor's code as
permanent or transient, and a code it does not know falls back to the HTTP
status. A message names one device token (`messaging.push.not_one_recipient`
otherwise; `TomPushService` sends one message per token). A permanent refusal
fails that message (`messaging.push.all_recipients_rejected`) — the commonest is
an app that was uninstalled (`UNREGISTERED` from FCM, `Unregistered` from APNs),
which is how an application learns to stop sending to that token. A transient
refusal defers it, and only it.

Push adds a third outcome: **a rejected credential.** An FCM `401` /
`UNAUTHENTICATED` or an APNs `ExpiredProviderToken` says nothing about the
notification. The transport discards the cached token, mints a new one and
submits once more; a second rejection fails the message permanently under
`messaging.push.credential_rejected`, because a credential refused twice in a
row is a configuration fault.

### HTTP/2

APNs answers only HTTP/2, and `dart:io`'s client speaks only HTTP/1.1. The wire
is therefore a `TomPushExchange`, picked from `TomPushProtocol.requiresHttp2`:
`TomHttp2PushExchange` (over `package:http2`) keeps one connection per host
open for reuse, which Apple asks of providers, and `TomHttp1PushExchange` runs
over the kernel's `TomServerChannel`. Both are injectable, which is how the
suite drives every answer without a network and runs the HTTP/2 exchange
against a local plain-text HTTP/2 server.

### Why these two ship and no SMS vendor does

[Describing a gateway](#describing-a-gateway) argues against vendor presets in
`lib/`, and push is the deliberate exception. There are two push services rather
than dozens of SMS gateways, each with one versioned API (FCM's HTTP v1, APNs'
`/3/device`) rather than a family of products, and a credential flow — a signed
service-account assertion, an ES256 provider token — that a deployment cannot
reasonably write as configuration. The argument's other half still holds: both
protocols are built from the vendors' published formats and tested against
scripted answers in those formats, **not against the live services**, which
need a registered app and a real device. A deployment's first send is the check
this repository cannot make.

### Push failure keys

The first two are `TomMessagingException`s thrown while a credential is built,
so they fail at startup. The rest are `TomDeliveryException`s from `send` or
from minting a token during it.

| Key | Classification | Raised when |
| --- | --- | --- |
| `messaging.push.bad_key` | — | The private key handed to `TomApnsProviderToken` or `TomFcmServiceAccountCredential` is not a PEM key of the expected type |
| `messaging.push.bad_service_account` | — | `TomFcmServiceAccountCredential.fromJson` is given text that is not JSON with `client_email` and `private_key` |
| `messaging.push.no_body` | permanent | The message has no text body, or an empty one |
| `messaging.push.credential_unavailable` | transient | The token endpoint could not be reached, or answered `408`, `425`, `429` or `5xx` |
| `messaging.push.credential_refused` | permanent | The token endpoint refused the service-account assertion. Carries the endpoint's `error` code as `providerCode` |
| `messaging.push.credential_rejected` | permanent | The push service rejected the credential, and rejected the freshly minted one too |
| `messaging.push.not_one_recipient` | permanent | The message names more or fewer than one device token. `TomPushService` sends one message per token |
| `messaging.push.gateway_deferred` | transient | The service refused the token in a way that may pass on a retry: the code classifies it as transient, or it is unclassified and the status is `408`, `425`, `429` or `5xx` |
| `messaging.push.unreachable` | transient | The request failed or did not answer within `timeout` |
| `messaging.push.all_recipients_rejected` | permanent | The token was refused permanently |

## Delivery Reports: What Happened After Acceptance

A transport's receipt records that the far side took responsibility, and for SMS
that is the *beginning* of delivery rather than the end. A gateway answers `202`
and hands back an id; the handset is reached, or is not, minutes or hours later,
and the carrier says so on a callback. `TomDeliveryReceipt.remoteId` exists
precisely so that callback can be matched to the message.

**The state a carrier reports is not the outcome a transport saw.** A message
can be `TomDeliveryOutcome.delivered` and `TomDeliveryState.failed`: accepted
for delivery, and then not delivered.

| State | Meaning | What it is worth doing about |
| --- | --- | --- |
| `delivered` | The carrier reached the recipient | — |
| `failed` | It did not, and will not try again | Stop using the address — the [suppression list](#acting-on-a-failure-the-suppression-list) does |
| `expired` | The carrier gave up after its own retry window | Worth re-sending later |
| `unknown` | A report arrived carrying a status this module does not recognise | Read `detail`; a carrier added a status |

`expired` is separated from `failed` because the remedies differ, and `unknown`
is kept rather than dropped because the report *happened* — and because it is
what an unmapped status maps to, which is what keeps a new carrier status from
being read as success.

### Three pieces, and why they are separate

| Piece | What it does | Why it is not part of the next |
| --- | --- | --- |
| `TomDeliveryReportProtocol` | Maps a carrier's callback to reports | The wire shape is a vendor's; the correlation is not |
| `TomDeliveryReportStore` | Remembers which message a `remoteId` belongs to | Durable and addressed by id; a protocol is pure |
| `TomDeliveryReportService` | Receives the callback over HTTP | Needs the endpoints pipeline; the other two do not |

The split is what lets a deployment whose gateway offers no callback still use
the store — recording the correlation costs nothing, and a support engineer
answering "was this delivered" can at least resolve an id — and lets one that
receives reports some other way (a file drop, a queue consumer) reuse the
protocol and the store without the endpoint.

### Wiring it

```dart
final reports = TomSqlDeliveryReportStore.named('main');
final suppressions = TomSqlSuppressionList.named('main');

final outbox = TomMessageOutbox(
  router: router..suppressions = suppressions,   // leaves suppressed out
  store: jobStore,
  reportStore: reports,          // remembers each carrier id
);

TomDeliveryReportEndpoint.install(
  store: reports,
  protocol: const TomFieldMappedDeliveryReportProtocol(
    batchPath: 'statuses',
    remoteIdPath: 'sid',
    statusPath: 'status',
    detailPath: 'message',
    codePath: 'code',
    atPath: 'occurredAt',
  ),
  verifier: TomSharedSecretCallbackVerifier(config.deliveryReportSecret),
  suppressions: suppressions,    // a failure suppresses its address
);
```

`reportStore` is optional and defaults to none: a deployment whose channels
report nothing back configures none, and nothing about delivery changes. Only
receipts that actually carry an id are remembered, so a transport with nothing
to put there writes no row nobody could match.

The correlation is written **before** the run is completed. A carrier can post a
status within the second, and an index written afterwards would have a window in
which the report is unmatchable.

### Why an index rather than the job store

The outbox already writes a run per message, so it is tempting to look the
message up there. `TomJobStore` is addressed by run id and offers no lookup by
any other field, so `remoteId` → message would be a full scan of every run ever
queued. The index is its own small table —
[`tom_delivery_report`](#the-correlation-table) — with the same memory-plus-SQL
pair every other store in the framework has.

### The correlation table

`TomMemoryDeliveryReportStore` is right for a test and for a process that only
cares while it runs; it is wrong for anything else, because a restart loses
every id and the reports that arrive afterwards match nothing.
`TomSqlDeliveryReportStore` is the durable half. Its DDL is declared once, as
`deliveryReportTable()`, and shipped as a reference migration under
`example/messaging/migrations/`; `test/framework_schema_test.dart` fails if the
two drift apart.

Each correlation also records the message's `tenant` (nullable — a message of
no tenant has none), so a report, which arrives carrying nothing but the
carrier's id, is attributed to the tenant it belongs to. See
[Messages per Tenant](#messages-per-tenant). It records the `addresses` the
message was sent to — its envelope, less any recipient the far side refused at
once — and the `providerCode` of the last report, which is what the
[suppression list](#acting-on-a-failure-the-suppression-list) reads.

Nothing purges automatically. `purgeSentBefore` exists so the retention decision
can be made — the index is a delivery audit trail, and how long to keep one is a
deployment's call, exactly as `TomMessageOutbox.purgeFinished` leaves it.

### Carrier presets

`TomFieldMappedDeliveryReportProtocol.twilio()` and
`TomFieldMappedDeliveryReportProtocol.vonage()` are the field mapping filled in
for the two carriers' documented delivery-report callbacks; the suite checks
each against the sample callbacks the carriers document. Another carrier is the
same constructor with its own field names and codes.

| Preset | Reads | Recipient | Event time |
| --- | --- | --- | --- |
| `twilio()` | The status callback form: `MessageSid`, `MessageStatus`, `ErrorCode` | `To` | None in the callback: the report is stamped on arrival |
| `vonage()` | The SMS delivery receipt, as a `GET` query or a JSON post: `messageId`, `status`, `err-code` | `msisdn` | `message-timestamp`, which has no zone and is read as UTC |

A carrier reports a full queue, a switched-off handset and a number that does
not exist alike as a failure, and only its error code tells them apart. Since
`failed` suppresses an address, the presets read the code: `codeStates` maps a
code to the state it means, and `unlistedFailureState` says what an unlisted
code on a failure means — `unknown` for both presets, so a code nobody has
classified suppresses nothing.

| Preset | `failed` (suppresses) | `expired` (worth a later attempt) | Unknown |
| --- | --- | --- | --- |
| `twilio()` | 30005 unknown handset, 30006 landline or unreachable carrier | 30001 queue overflow, 30003 unreachable handset, 30008 unknown error | 30002, 30007 and every unlisted code |
| `vonage()` | 3 absent subscriber (permanent), 4 call barred, 9 illegal number, 11 unroutable, 12 destination unreachable, 14 blocked by carrier | 2 absent subscriber (temporary), 7 handset busy, 8 network error | Every other code |

Without a code table — a mapping configured by hand — a status read as a
failure stays a failure. Every mapping reads `bounce` and `bounced` as failures,
the words email providers use.

### Acting on a failure: the suppression list

Without one, a report that an address does not exist is recorded and nothing
acts on it, so the next message goes to the same dead address.
`TomSuppressionList` is what a report changes. Install one on the endpoint and give the same list to the
router that sends:

| Step | Who | What |
| --- | --- | --- |
| A `failed` report is recorded | `TomDeliveryReportEndpoint` | Suppresses its address (`applyReport`) |
| A message is sent | `TomMessageRouter.send` | Leaves suppressed recipients out before the transport is called |
| Every recipient is suppressed | the router | Calls no transport; the receipt is `TomDeliveryOutcome.suppressed`, final, with the recipients in `rejectedRecipients` |
| Some recipients are suppressed | the router | Sends to the rest; the receipt reports the suppressed ones in `rejectedRecipients` |

**Only `failed` suppresses.** An expiry is worth another attempt later, and an
unknown state is not evidence. A failure suppresses the address the report
names (the presets read it), or the message's single address. A message to
several addresses whose report names none suppresses nothing: which of them
failed is not known, and suppressing all of them would stop mail to the ones
that work.

**The key is the channel and the normalised address**: an email address
without case, a phone number by its digits, so `+44 7700 900000` and Vonage's
`447700900000` are one number. The list is the deployment's, not a tenant's —
an address a carrier refuses is refused for every tenant — and each entry
records the tenant, message, carrier id, code and words of the report that
added it.

`release(channel, address)` lifts a suppression, `find` and `all` read the list
for an operator, and `suppress` adds an address by hand.
`TomMemorySuppressionList` is right for a test; `TomSqlSuppressionList` keeps
the list in `tom_message_suppression`, declared once as `suppressionTable()` and
shipped as a reference migration under `example/messaging/migrations/`, in the
same pair every framework store has. Build it over a data source that is not
routed per tenant.

### The endpoint is public, and gated by a verifier

A carrier's callback is a machine on someone else's network with no account
here. It cannot present a bearer token, so `@TomAuthenticatedAccess` — which the
file endpoint uses and which the pipeline applies by default — would refuse
every real report. The route is `@TomPublicAccess` and carries its own gate: the
`TomDeliveryCallbackVerifier` handed to `install`, which decides whether a
request comes from the carrier. Three ship:

| Verifier | For | What it checks |
| --- | --- | --- |
| `TomSharedSecretCallbackVerifier` | A carrier, or a gateway in front of one, that can add a header to its callback | A shared secret in a header |
| `TomTwilioCallbackVerifier` | Twilio status callbacks | `X-Twilio-Signature`, computed under the account's auth token |
| `TomVonageCallbackVerifier` | Vonage (SMS API) delivery receipts | The `sig` parameter, computed under the account's signature secret, and the receipt's age |

A verifier sees the callback as it arrived — a `TomDeliveryCallbackRequest` with
the method, the URL, the headers, the body read once and the parameters (the
query and, for an `application/x-www-form-urlencoded` body, its fields) — and
`handle` asks it **before anything is decoded**, so an unverified body is never
parsed. Every comparison is in constant time (`tomConstantTimeEquals`): the
endpoint is public, and an answer that comes back sooner for a wrong first byte
gives the secret away a byte at a time. Another carrier's signature scheme is a
subclass implementing `verify`.

**Refusing is the default.** Nothing is installed until `install` is called, and
an uninstalled endpoint answers `503` to everything. The opposite default ships
an open endpoint to anyone who mounts the component without reading this
paragraph. `verifier` has no default, and each verifier refuses an empty secret
at construction (`messaging.delivery_report.empty_secret`), because a gate that
lets everything through is worse than no gate — it reads like one.

The route takes `POST` and `GET`: most carriers post their reports — as JSON
or, like Twilio, as a form — and Vonage can send its receipts as a `GET` with
the report in the query string. The report is read from a JSON body, a form
body or the query string, whichever the callback carries.

#### A shared secret

```dart
TomDeliveryReportEndpoint.install(
  store: reports,
  protocol: protocol,
  verifier: TomSharedSecretCallbackVerifier(
    config.deliveryReportSecret,
    // header: 'x-my-gateway-secret',   // default: x-tom-delivery-secret
  ),
);
```

The carrier presents the secret in the header — `x-tom-delivery-secret` unless
another is named. A header rather than a query parameter, because a URL is
logged by every proxy between here and the carrier, and a secret in a log is a
secret somebody has to rotate.

That is a weaker guarantee than a token, and it is stated rather than glossed.
What the secret buys is that a passer-by cannot mark messages delivered; what it
does not buy is confidentiality of the secret itself, which travels on every
callback and is only as safe as the TLS under it. Nor does it stop a replay: a
captured callback presents the same secret again. A deployment wanting more puts
the endpoint behind a gateway that does mutual TLS and keeps the verifier as the
second factor — or, for a carrier that signs its callbacks, uses that carrier's
signature instead.

#### Twilio's request signature

```dart
TomDeliveryReportEndpoint.install(
  store: reports,
  protocol: TomFieldMappedDeliveryReportProtocol.twilio(),
  verifier: TomTwilioCallbackVerifier(
    config.twilioAuthToken,
    publicUrl: Uri.parse('https://api.example.com/'),   // behind a proxy
  ),
);
```

Twilio posts a status callback as a form and signs it in `X-Twilio-Signature`:
HMAC-SHA1 under the account's auth token, base64, over the full URL it called —
scheme through query string — followed by the POST parameters sorted by name,
each name and value appended with no delimiter. A JSON callback is signed over
the URL alone, and the URL then carries `bodySHA256`, the hex SHA-256 of the
body, which is checked too. The auth token never travels, so a captured
callback does not give it away, and a changed parameter, URL or body fails the
signature.

The URL is the one **Twilio called**, which behind a proxy or load balancer is
not the one this server receives. `publicUrl` names it: its scheme, host and
port replace the received URL's, and its path is put in front of the received
path, so `publicUrl: https://api.example.com/` in front of
`http://app:8080/messaging/delivery-report` checks the signature over
`https://api.example.com/messaging/delivery-report`. Twilio keeps or drops the
port depending on the product, so a URL is accepted signed with or without it.

What it does not protect against is a **replay**. Twilio puts no timestamp in
the signature, so a captured callback can be posted again and still verifies;
a replayed status report records the same state again, which the correlation
index tolerates.

#### Vonage's request signature

```dart
TomDeliveryReportEndpoint.install(
  store: reports,
  protocol: TomFieldMappedDeliveryReportProtocol.vonage(),
  verifier: TomVonageCallbackVerifier(
    config.vonageSignatureSecret,
    method: TomVonageSignatureMethod.sha256,   // as set in the dashboard
    // maxAge: const Duration(minutes: 5),     // the default
  ),
);
```

Vonage signs a delivery receipt in its `sig` parameter, over every other
parameter, `timestamp` (UNIX seconds) included: each value with `&` and `=`
replaced by `_`, the parameters sorted by name and joined as `&name=value`, then
hashed by the method the account is set to in the Vonage dashboard —
`TomVonageSignatureMethod.md5hash` (MD5 over the string followed by the secret,
lowercase hex, the default) or an HMAC keyed by the secret, `md5`, `sha1`,
`sha256` or `sha512` (uppercase hex). The parameters are read from the query, a
form body or a flat JSON body, whichever the receipt arrived in.

Because the timestamp is signed, a receipt whose `timestamp` is further than
`maxAge` from now is refused: a captured receipt cannot be replayed after that
window. Five minutes is the default, as Vonage's own client libraries allow;
within the window a replay still verifies, and records the same state again.

#### What a carrier is told

| Situation | Status | Why |
| --- | --- | --- |
| report recorded | `200` | A `failed` report also suppresses its address, when a suppression list is installed |
| some of a batch matched | `200` | A carrier cannot act on "three of your five ids are unknown to me", and re-posting would re-report the ones that matched |
| body carried no readable report | `400` | A carrier retries a `5xx` and gives up on a `4xx`; a malformed body will not parse on the second attempt either |
| no correlation for the id | `404` | Not an error here — another deployment may share the carrier account — but the carrier's dashboard should show the mismatch |
| not verified: secret or signature missing or wrong, or a Vonage receipt outside `maxAge` | `401` | |
| nothing installed | `503` | A `404` would read as "wrong URL" |

#### Failure keys

| Key | Answered with | Raised when |
| --- | --- | --- |
| `messaging.delivery_report.recorded` | `200` | At least one report in the callback matched a remembered id |
| `messaging.delivery_report.not_configured` | `503` | The component is mounted and `install` was never called |
| `messaging.delivery_report.unauthorized` | `401` | The installed verifier refused the request: the shared secret or the signature is missing or wrong, or a Vonage receipt is older than `maxAge` |
| `messaging.delivery_report.unreadable` | `400` | A body that is not a form is not JSON, or a form body cannot be decoded |
| `messaging.delivery_report.no_report` | `400` | The body parsed and the protocol found no report in it |
| `messaging.delivery_report.unknown_message` | `404` | Nothing was remembered under any id the callback named |
| `messaging.delivery_report.empty_secret` | — | A verifier was constructed with an empty secret, auth token or signature secret; a `TomMessagingException` at construction, not a callback answer |
| `messaging.delivery_report.unknown_datasource` | — | `TomSqlDeliveryReportStore.named` was given a data source that is not registered; a `TomServerException` at construction |
| `messaging.suppression.unknown_datasource` | — | `TomSqlSuppressionList.named` was given a data source that is not registered; a `TomServerException` at construction |

## Idempotent Receiver (Inbox)

A broker that promises at-least-once delivery redelivers every message whose
acknowledgement it did not receive — after a consumer crashed between doing the
work and acknowledging it, after a network blip, after a rebalance moved the
partition to another node. A consumer that simply does the work again charges a
card twice or sends a second welcome mail. `TomInbox` closes that gap: it
records each `(consumer, message id)` pair in the same database transaction as
the consumer's work, and skips the work for a pair it has already recorded. At
least once *delivered* becomes exactly once *processed*.

This is the receiving counterpart of [`TomMessageOutbox`](#delivery-semantics-one-retry-mechanism),
which is idempotent on `TomMessage.id` on the sending side.

### Using it in a consumer

```dart
final inbox = TomSqlInbox(ordersDataSource);

Future<void> onDelivery(BrokerDelivery delivery) async {
  final outcome = await inbox.process(
    'billing',                            // the consumer
    delivery.messageId,                   // stable across redeliveries
    () => chargeOrder(delivery.payload),  // writes through ordersDataSource
    acknowledge: delivery.ack,            // the broker's acknowledgement
  );
  if (outcome == TomInboxOutcome.duplicate) {
    log('already charged: ${delivery.messageId}');
  }
}
```

`process(consumer, messageId, work, {acknowledge})` answers a
`TomInboxOutcome`:

| Outcome | Meaning |
| --- | --- |
| `processed` | The message was new: `work` ran and was committed together with its record. |
| `duplicate` | The consumer had processed the message before: `work` did not run. |

The **consumer** is part of the key. Two consumers of one message — a billing
projection and a notifier — each process it once, so each names itself: a
consumer name is the identity of one handler, not of one node, and every node
running that handler uses the same name.

The **message id** must be the one the broker carries unchanged on every
redelivery — an id the producer assigned, or the broker's own message id. A
per-delivery handle (a delivery tag, a receipt handle) changes on each
redelivery and would make every redelivery look new.

The consumer name is 1 to 150 characters and the message id 1 to 191; anything
else is refused with a `TomInboxException` before anything is written (see
[Inbox failure keys](#inbox-failure-keys)).

`acknowledge` is optional. A consumer whose broker acknowledges by other means
— a client that acknowledges when the handler returns, a commit of consumed
offsets on the consumer's own schedule — leaves it out, and `process` still
records, runs and answers the outcome.

### Record, work, commit, then acknowledge

`process` runs in a fixed order, and the order is the whole guarantee:

1. **In one transaction**, it inserts the `(consumer, message id)` row and runs
   `work`. The table's primary key refuses the insert for a pair already
   recorded; the inbox then answers `duplicate` without running `work`.
2. **After the commit**, it calls `acknowledge` — for a `duplicate` as well, so
   the broker stops redelivering a message that was processed before.

Each place a crash can land is covered:

| The consumer stops… | What is in the database | What the broker does | What the next delivery does |
| --- | --- | --- | --- |
| before the commit | nothing — the record and the work rolled back together | redelivers | processes it: the record is not there |
| after the commit, before the acknowledgement | the record and the work | redelivers | finds the record, skips the work, acknowledges |
| after the acknowledgement | the record and the work | nothing | — |

The step `process` wraps is `recordAndRun(consumer, messageId, work)`: the
record and the work, atomically, without the validation and without the
acknowledgement. It is public so an inbox over another store implements one
method, and `process` keeps the ordering for every implementation.

### When something fails

| What fails | What happens |
| --- | --- |
| `work` throws | The transaction rolls back — the record with it — `acknowledge` is not called, and `process` rethrows the error. The broker redelivers, and the redelivery runs `work` again: a failed message was never processed. |
| The commit fails | `process` throws the transaction manager's `TomTransactionException` and does not acknowledge. The broker redelivers; the record and the work commit or fail together, so the redelivery either runs `work` or is a `duplicate`, never half of each. |
| `acknowledge` throws | The work and the record are committed; the error propagates from `process`. The broker redelivers, and the redelivery is a `duplicate` that is acknowledged — nothing runs twice. |
| An invalid consumer or message id | `TomInboxException`, before anything is written and before `acknowledge`. |

`process` must run **outside** any transaction already in progress.
`TomTransactionManager.runInTransaction` joins a running transaction rather than
opening its own (see [transactions.md](transactions.md#transaction-scopes)), so
inside one the record and the work would commit only when the outer transaction
does — after `acknowledge` has already told the broker the message was handled.
A consumer loop is not on the request path and has no transaction of its own,
which is the case `process` is built for.

### The work must write to the inbox's data source

The guarantee holds only for what commits together with the record. `work` must
therefore write through the **same data source** the inbox was built over:
every statement it issues joins the transaction `process` opened, and commits or
rolls back with the record. Work on a second data source joins that transaction
only when both are two-phase data sources (`MariaDbXADatasource`,
`PostgresXADatasource` — see [transactions.md](transactions.md)); over a
one-phase second data source the two can come apart.

With tenancy, that means the tenant's data source. `tom_message_inbox` is a
tenant table: the inbox places its data source on every call
(`placedDatasource`), so an inbox built once over the base data source records a
message in the data source of the tenant in context — its own schema or
database, or its type's shared schema — where the consumer's routed work writes
too, and the record names the tenant. A message is processed once per tenant and
consumer — see [Framework Tables](tenancy.md#framework-tables).

**Work that is not a database write is not covered.** A call to a payment
provider, an e-mail sent directly, a message published to another broker — none
of these rolls back with the transaction, so a crash after the call and before
the commit repeats it on redelivery. Such a call has to be idempotent itself
(the provider's idempotency key, set to the message id), or be turned into a
database write inside `work` that a later step acts on once it has committed.
A message queued on an outbox whose store is a `TomSqlJobStore` is such a
write: it commits with the record (see
[Queueing Inside a Transaction](#queueing-inside-a-transaction)).

### Concurrent deliveries

Two deliveries of one message processed at the same moment — two nodes after a
rebalance, or a redelivery that overtakes a slow first attempt — are serialised
by the database. The second insert waits on the first transaction's key; when
the first commits, the second finds the row and answers `duplicate`, and when
the first rolls back, the second claims the message and runs `work`. Neither
consumer has to coordinate with the other.

### Purging the records

Every processed message leaves a row, and nothing purges them automatically.
`purgeProcessedBefore(before)` removes the records of messages processed before
`before` and answers how many it removed; `processed_at` is indexed, so the
purge does not scan the table.

A record must outlive every redelivery of its message: a record purged while the
broker can still redeliver the message lets that redelivery run the work again.
So `before` lies further back than the broker's longest redelivery window — its
message retention, or the delay after which it moves a message to a dead-letter
queue — and how long that is is a deployment's knowledge, not the inbox's. Run
the purge as a scheduled job of the application with that margin, for example
a daily job removing records older than twice the retention.

`hasProcessed(consumer, messageId)` answers whether a pair is recorded, for an
operator or a test; a consumer does not need it, because `process` asks the
question atomically.

### Provisioning the table

`TomSqlInbox(datasource, {table, createSchema, clock})` keeps its records in
`tom_message_inbox` (`defaultInboxTable`), declared once by `inboxTable(table)`:

| Column | Type | Carries |
| --- | --- | --- |
| `tenant` | `VARCHAR(32)`, primary key, default `''` | the tenant in context when the message was processed; `''` for none |
| `consumer` | `VARCHAR(150)`, primary key | the consumer name — short enough that the composite key stays within the index length a `utf8mb4` column allows |
| `message_id` | `VARCHAR(191)`, primary key | the message id |
| `processed_at` | `DATETIME(6)`, indexed, UTC | when the message was processed; the purge reads it |

With `createSchema` left `true`, the table is created on first use.
`ensureSchema()` does that explicitly — idempotent, and called by every
operation — so a start-up can provision the table before the consumer loop
begins. It runs **outside** the consumer's transaction, because MariaDB commits
DDL implicitly and would end that transaction half way.

A deployment whose database user may not run DDL applies the reference migration
instead and passes `createSchema: false`:

- `example/messaging/migrations/tenant/default/main/[1]-create_tom_message_inbox.sql`,
  in the framework's canonical DDL;
- `example/messaging/migrations_postgresql/tenant/default/main/[1]-create_tom_message_inbox.sql`,
  its generated PostgreSQL form (see
  [db_migration.md](db_migration.md#reference-migrations-for-postgresql-and-sqlite)).

An inbox over a renamed table ships no migration of its own:
`inboxTableDdl(name)` returns the `CREATE TABLE` for the name passed to the
constructor. The table is framework-owned and listed by `frameworkOwnedTables`
(its `inbox` parameter), so the convergence check holds the declaration, the
reference migration and a live database to one shape (see
[db_migration.md](db_migration.md#the-frameworks-own-tables)).

`deleteAll()` empties the table; it is not part of `TomInbox`, because no
consumer should want it, and exists for provisioning and tests. `clock` supplies
the processing time, for a test that purges by date.

### The memory inbox

`TomMemoryInbox({clock})` keeps the records in a map of the process. It
honours the same contract — a duplicate is skipped and acknowledged, a failing
`work` records nothing and is not acknowledged, a delivery arriving while the
same message is being processed waits for it — and it is what a unit test and
`example/messaging/inbox_example.dart` use.

It forgets everything on restart, so it **cannot stand behind a durable
broker**: a redelivery after a restart finds no record and runs the work again.
And there is no transaction around `work` — if `work` changed state in memory
before it threw, that change stays. Use it for a test, or for a single process
whose work is in memory too.

### Broker-neutral by design

The inbox does not know the broker. `process` takes the message id and two
functions — the work and the acknowledgement — so any broker's consumer loop
uses it the same way: a queue client acknowledges a delivery, a log-based client
commits an offset, a webhook receiver answers `200`. A handler of the
[message bus](../../tom_core_message_bus/doc/message_bus.md) wraps its work in
`process` the same way, with the delivery's `ack` as the acknowledgement and
`TomBusMessage.id` as the message id; the bus's broker adapters —
`tom_core_message_bus_nats` (NATS JetStream), `tom_core_message_bus_rabbitmq`
(RabbitMQ) and `tom_core_message_bus_kafka` (Kafka through a REST proxy) —
live in `tom_core_extensions`.

### Inbox failure keys

| Key | Raised when |
| --- | --- |
| `messaging.inbox.invalid_consumer` | The consumer name is empty or longer than 150 characters; a `TomInboxException` from `process`, before anything is written |
| `messaging.inbox.invalid_message_id` | The message id is empty or longer than 191 characters; a `TomInboxException` from `process`, before anything is written |

## Configuration and Secrets

The declarations live on `TomBaseServerConfiguration`:

| Setting | Default | Meaning |
| --- | --- | --- |
| `smtpHost` | *unset* | Unset means **this deployment sends no mail** |
| `smtpPort` | `0` | Unconfigured sentinel; resolved from the security mode (25 / 587 / 465) |
| `smtpSecurity` | `startTls` | `none` \| `startTls` \| `implicitTls`; an unrecognised value refuses the start |
| `smtpUsername` / `smtpPassword` | *unset* | Credentials; **`smtpPassword` is secret-bearing** |
| `smtpFromAddress` / `smtpFromName` | *unset* | The default sender for messages composed without one |
| `smtpClientName` | `localhost` | The name announced in `EHLO` |
| `smtpAllowInsecureCertificate` | `false` | Development only |

Two rules govern the secret, per the CodeSpecs configuration model:

1. **The declaration is authorable; the value is not.** `smtpPassword`'s shape
   and source key live in configuration so they are known and documented. Its
   *value* is supplied out-of-band at deploy time through the ordinary
   precedence chain — configuration tree, OS environment, `.env`, command line —
   and must never be written into a spec or a checked-in configuration tree.
2. **A missing secret fails at startup, not at the first notification.**
   `TomSmtpSettings` rejects a username with no password at construction, so a
   deployment that forgot to supply it gets a message naming the setting rather
   than a `535` hours later.

`TomSmtpSettings.toString()` never includes the password.

```dart
final settings = TomSmtpSettings.fromConfiguration(config);   // null ⇒ no mail
router.register(settings == null
    ? const TomNoOpMessageTransport()
    : TomSmtpTransport(settings));
```

An unset host returning `null` rather than throwing is deliberate: a test run, a
local build and a CI job all want a server that composes messages and never
delivers them, and that should not require a mail server to be reachable.

`smtpSecurity` **refuses a typo**: an unrecognised value throws a
`TomMessagingException` keyed `messaging.smtp.unknown_security` from
`fromConfiguration`, which stops the start, rather than being guessed at — a
misspelling can neither downgrade a deployment to plaintext nor go unnoticed.

The SMS gateway follows the same shape:

| Setting | Default | Meaning |
| --- | --- | --- |
| `smsEndpoint` | *unset* | Unset means **this deployment sends no SMS**; must be `http` or `https` |
| `smsApiKey` | *unset* | The gateway credential; **secret-bearing** |
| `smsApiSecret` | *unset* | The second half of a pair; **secret-bearing**, required only by `basic` |
| `smsSenderId` | *unset* | The default sender shown on the handset |
| `smsAuthScheme` | `bearer` | `none` \| `bearer` \| `basic`; an unrecognised value refuses the start |
| `smsTimeoutSeconds` | `30` | A timeout is **transient** — the message may well have been accepted |
| `smsMaxSegments` | `3` | The deployment's segment cap; `0` disables it |

The credential is never presented to the gateway by accident and never carried
to it from elsewhere: `TomServerCallSpecs.includeBearerAuthentication` is set to
`false` on every gateway call, because the kernel call layer would otherwise
inject the *caller's* bearer token — handing a user credential to a third party.
`TomSmsGatewaySettings.toString()` never includes `smsApiKey` or `smsApiSecret`.

`smsAuthScheme` refuses a typo the same way (`messaging.sms.unknown_auth_scheme`):
a scheme taken for another would present the credential the wrong way, or not
at all, to a paid API.

## The MIME Document

`TomMimeEncoder` renders a `TomMessage` as an RFC 5322 message. The structure
follows the content rather than being fixed:

| Content | Structure |
| --- | --- |
| One body, no attachments | A single part |
| Text + HTML | `multipart/alternative` |
| Bodies + inline attachments (`contentId` set) | `multipart/related` |
| Bodies + file attachments | `multipart/mixed` |

Headers are written From / To / Cc / Reply-To / Subject / Date / Message-ID /
MIME-Version. A caller header of one of those names (any case) **replaces** the
framework's in its place — a `Message-ID` from a system that owns its own
identifiers, say — so no field is written twice; the caller's other headers
follow. `Content-Type` and `Content-Transfer-Encoding` are the body's, written
for the structure the encoder produces; a caller value for them is ignored and
logged. Non-ASCII header values are RFC 2047 encoded;
base64 bodies are wrapped at 76 columns.

There is no `Bcc:` header, ever. See [the message shape](#the-message-shape).

## Delivery Semantics: One Retry Mechanism

A queue with retries, backoff, at-most-one-runner-per-item and failure alerts is
substantial machinery, and this framework already has it: the kernel's job
scheduler. A second one here would mean two backoff curves to tune, two places a
message can get stuck, and two answers to "why hasn't this been delivered".

So **`TomMessageOutbox` owns no retry logic whatsoever.** It enqueues a job run
per message; the scheduler does the rest:

| Concern | Where it lives |
| --- | --- |
| Durability across restarts | `TomJobStore` |
| Retry count and backoff | `TomRetryPolicy` |
| One delivery at a time per message | The run's coordination lease |
| Recovering a run whose node died | The scheduler's lease timeout |
| Failure reporting | `TomJobAlertSink` |
| Giving up permanently | `TomPermanentFailure` on the thrown error |

The outbox contributes only the *shape* of the run: a message as the payload, a
body that hands it to a `TomMessageRouter`.

**Worked example.** `advanced_ops_server`'s digest job composes a message and
hands it over; a *second* scheduler delivers it. `test/ops_digest_test.dart`
asserts the consequence that makes the split worth having — a failed send is
redelivered **without recomposition**, so the digest a reader eventually receives
is the one that was true when it was composed. The job itself therefore declares
`TomRetryPolicy.none`: the retry budget belongs to the outbox, per message. See
[`README_advanced_14_operations.md`](../../tom_core_samples/README_advanced_14_operations.md).

Three consequences of that choice, each of which is a deliberate detail:

**The outbox runs its own scheduler.** A scheduler has one dispatcher, and a
delivery body holds a live transport — a socket factory, an open connection —
which cannot be copied into an isolate. Delivery is also the wrong kind of work
for one: it is latency-bound, not CPU-bound, so awaiting a socket already leaves
the event loop free. Rather than making that a rule callers must remember, the
outbox constructs an inline-dispatching scheduler of its own. Point it at the
same `TomJobStore` as the application's scheduler and the two coexist by design
— the scheduler declines to claim runs whose job it has not registered.

**`send` enqueues directly rather than through the schedule's event stream.**
The scheduler collapses events arriving in the same clock instant into a single
windowed run. That is correct for a trigger — two ticks of the same moment are
one moment — and catastrophic for an outbox, where two messages composed in the
same microsecond are two messages. For the same reason each run is enqueued
with `windowed: false` (see
[scheduling.md](scheduling.md#runs-enqueued-outside-a-schedule)): it takes no
window, so two messages queued in the same microsecond — on one node or on two —
keep two runs instead of sharing the store's one-run-per-window key, the second
replacing the first. The run's `scheduledFor` is the instant it was queued; its
id is its identity in the store, and the run is due at once.

**The run id is the message id.** `'<jobName>:<messageId>'`, which makes the
message its own idempotence key: `send` asks the store for a run under that id
first, and a message whose run is there — queued, delivered, or failed for good
— is not queued again; `send` answers `false`. A caller retrying a `send` it is
unsure completed must not cause two deliveries, and that holds however long
after the first delivery the retry comes, because a finished run stays in the
store until `purgeFinished` removes it (see
[What "Queued" Guarantees](#what-queued-guarantees)). A dispatcher that derives
its message ids from what it is sending — the
[notifications module](notifications.md#dispatch-and-idempotence) does — can
therefore re-run after a crash halfway through and queue only what the first
run did not.

**A message can wait for an instant.** `send(message, notBefore: instant)`
queues the run due at `instant` rather than now: it is durable from the moment
it is queued and is first attempted at the first tick after `instant`. An
instant already past is the same as none. The notifications module holds a
notification through its recipient's quiet hours this way.

The default retry policy is five attempts over a widening backoff — five rather
than the framework default of three, because a mail relay's transient refusals
(greylisting above all) are routinely measured in minutes, and a budget that
expires inside the greylist window turns a deliberate delay into a lost message.

**The HTTP transports' calls run under the outgoing-call policies.** The
webhook and SMS transports, the push transport's HTTP/1.1 exchange and the FCM
credential's token exchange send through a kernel `TomServerChannel`, whose
default client is a `TomResilientClient`: each call is bounded by its
destination's timeout, circuit breaker and bulkhead (the `httpClient` key, see
[configuration.md](configuration.md#outgoing-http-calls)). A delivery is a
`POST`, which the client does not repeat unless the request carries an
`Idempotency-Key` header, so the outbox stays the one retry mechanism. A call the
policy abandons or refuses — a timeout, an open circuit, a full bulkhead — is
an unreachable gateway, a transient failure the outbox redelivers. The APNs
exchange over HTTP/2 (`TomHttp2PushExchange`) and SMTP do not use HTTP/1.1 and
are bounded by their own timeouts only.

## What "Queued" Guarantees

**At-least-once** — the same guarantee the scheduler states for every job. A
message whose delivery succeeded but whose completion was not recorded before
the process died is delivered again. That is a property of every durable queue
talking to a system without transactional handoff, SMTP very much included, and
it is stated here rather than papered over.

The default store is `TomMemoryJobStore`, which is right for tests and wrong for
production: an outbox on a memory store loses everything queued when the process
stops, which is precisely the failure queuing exists to prevent. Supply a
durable store for any deployment that means it.

Nothing purges automatically. A delivered message stays in the store as a
completed run, which is a delivery audit trail and may be worth keeping; how
long is a deployment's decision, so `purgeFinished(before)` exists but is never
called on your behalf. The completed run is also what makes a repeated `send`
of the same message id a no-op, so purging a run is what lets its id be queued
again: keep runs at least as long as a caller may retry.

## Queueing Inside a Transaction

A message queued with `send` (or `sendNow`) inside a database transaction —
`TomTransactionManager.runInTransaction`, a `@TomTransactional` endpoint —
commits or rolls back **with that transaction** when the outbox's store is a
`TomSqlJobStore`. "The business write plus the e-mail it announces" is one
unit, without a broker: a rolled-back order leaves no confirmation mail in the
queue, and a committed one always has its mail queued.

```dart
await TomTransactionManager.runInTransaction((_) async {
  await orders.insert(order);                       // the business write
  await outbox.send(TomMessage.email(               // queued in the same unit
    to: [TomRecipient(order.customerEmail)],
    subject: 'Order received',
    text: 'Order ${order.number} is on its way.',
  ));
});
```

The queue row is written by `TomSqlJobStore.enqueue`, and the idempotence check
before it (`findRun`) reads where `enqueue` writes, so a transaction sees the
runs it queued itself — a second `send` of the same message id in the same
transaction answers `false`. How the row joins the transaction depends on where
the store's data source sits relative to the transaction's writes:

| Store's data source | How the enqueue joins | What commit and rollback mean |
| --- | --- | --- |
| The data source the transaction writes to | The SQL data source enlists in the zone's current transaction on its first statement, so the enqueue runs in the **same branch**, on the same connection. | One commit. A rollback leaves no outbox row. |
| A different data source | The store's data source enlists as a **participant of its own**; `TomTransaction.participantIds` lists both. | A rollback undoes both. The commit is the coordinator's per-participant commit: with two one-phase data sources a failure between the two commits can leave one committed (outcome `partiallyCommitted`). Only two XA data sources (`MariaDbXADatasource`, `PostgresXADatasource`) commit both in two phases. |
| The unrouted base data source, under `schema` tenancy | The current tenant's data source is routed (`TomDataSourceInfo.route`) to one on the same server (`TomSqlDatasource.canQualify`), so `enqueue` and `findRun` run on the **tenant's** data source, with the store's table qualified by the base schema (`TomSqlDatasource.qualify`). | One commit, on the tenant's branch. The row lands in the base table, which is where the scheduler polls. |
| The base data source, under `database` tenancy on another server | `canQualify` fails, so the store's data source enlists as a participant of its own. | As for a different data source. |

The guarantee covers the queueing, not the delivery: the row commits with the
transaction, and the outbox's scheduler delivers it afterwards, at least once —
see [What "Queued" Guarantees](#what-queued-guarantees).

**A `TomMemoryJobStore` joins no transaction.** The outbox's default store,
used when `store` is omitted, queues the message at once: a rollback after
`send` leaves it queued and delivered. A deployment that relies on the
guarantee supplies a `TomSqlJobStore`.

**Provision the schema before serving traffic.** `TomSqlJobStore.ensureSchema`
never runs inside the caller's transaction: its `CREATE TABLE IF NOT EXISTS`
runs in a transaction scope of its own
(`TomTransactionManager.runInTransactionScope`), on a connection of its own,
because on MariaDB a DDL statement commits the transaction its connection
holds. Calling `ensureSchema()` at start-up keeps that extra connection off the
request path; with `createSchema: false` the store creates nothing and the
migrations own the tables — see
[scheduling.md](scheduling.md#queueing-in-a-transaction).

## The Bus Relay

A service that publishes to a message bus as a consequence of a database write
has two wrong places to publish. Inside the transaction, the publish cannot be
undone: a transaction that then rolls back leaves a message announcing a write
that never happened. After the commit, the message is lost when the process
stops between the two. `TomBusRelay` is the transactional outbox for the bus
([`tom_core_message_bus`](../../tom_core_message_bus/README.md)): `publish`
writes a job run to the relay's `TomJobStore` — in the caller's transaction on
a `TomSqlJobStore`, exactly as the message outbox does — and the relay's own
scheduler publishes it to the bus after the commit, retrying a publish the bus
refused.

```dart
final relay = TomBusRelay(bus: bus, store: jobStore); // a TomSqlJobStore
relay.start();

await TomTransactionManager.runInTransaction((_) async {
  await orders.insert(order);                         // the business write
  await relay.publish('orders', {'orderId': order.number}); // in the same unit
});
```

`publish<T>(topic, payload, {key, headers, id, codec})` has the arguments of
`TomMessageBus.publish` and answers the message id — `id` when given, a new
`msg-` id otherwise. It encodes the payload at once, with `codec` or the
reflection codec, so a payload that is not JSON is refused before anything is
queued (`message_bus.payload.not_json`). The run is
`'<jobName>:<messageId>'`, enqueued with `windowed: false` so it takes no
window and the id is its key, carrying the topic, key, headers, the encoded
payload and the current trace position.

| Constructor argument | Default | What it is |
| --- | --- | --- |
| `bus` | required | The `TomMessageBus` the messages are published to. Not owned: `close` leaves it open. |
| `store` | `TomMemoryJobStore` | The queue. A memory store is for tests: it joins no transaction and loses what it holds when the process stops. |
| `jobName` | `tomBusRelayJobName` (`messaging.bus_relay`) | The job the relay registers, and the prefix of every run id. Stable across restarts: it ties queued runs to the relay that publishes them. |
| `retryPolicy` | 10 attempts, 5 s to 5 min | How a publish the bus refused is retried. |
| `timeout` | 30 s | How long one publish may take. |
| `tickInterval` | 1 s | How often a started relay looks for due runs. |
| `clock`, `onAlert`, `lock` | — | The scheduler's clock, alert sink (a publish failed for good) and lease lock. |

`start()` runs a `tick()` every tick interval. `tick()` publishes what is due,
one message after another, and completes when a pass of the scheduler
publishes nothing more — the queue is empty, what is left waits for a retry, or
another node holds the relay's lease; a tick asked for while one runs joins it.
`close()` stops publishing, waits for the tick under way and closes the relay's
scheduler.

### Publishing in a transaction

A relay on a `TomSqlJobStore` writes its run through `TomSqlJobStore.enqueue`,
so the run joins the transaction as an outbox message does — in the branch of
the data source the transaction writes to, as a participant of its own on
another, on the tenant's branch under `schema` tenancy; the table in
[Queueing Inside a Transaction](#queueing-inside-a-transaction) holds for the
relay unchanged. A rolled-back transaction publishes nothing; a committed one
publishes once.

### What the relay guarantees

**Exactly one run per message id, and at least one publish.** A message id the
store already holds a run for — queued, published or failed for good — is not
queued again, so a caller retrying a `publish` it is unsure completed queues no
second message. The publish itself is at least once, as the bus's delivery is:
a publish whose acknowledgement was lost is made again, and it is made under the
queued message id, so the consumers see the same `TomBusMessage.id` and an
inbox recognises the repeat.

A publish the bus refused — it threw — is retried under `retryPolicy`; once the
attempts are spent the run fails for good and `onAlert` is told. A run whose
stored payload is not a message fails for good at once.

| Failure | What happens |
| --- | --- |
| The transaction rolls back | Nothing is published: the run was never committed |
| The process stops after the commit, before the publish | The run stays queued; the next relay on the store publishes it |
| The process stops during the publish | The run stays claimed; once its lease has run out (the scheduler's `leaseTimeout`, 15 minutes by default) a relay re-queues it — the relay's job requests recovery — and publishes it again |
| The broker took the message, the completion was not recorded | Published again under the same id: a duplicate, never a loss |

**One node relays at a time.** The relay's job does not overlap
(`allowOverlap: false`), so its lease is the job's: with a `lock` shared by the
nodes — a `TomSqlLeaseLock` over the store's data source — the cluster
publishes one message at a time, and in the order the messages were queued. A
message whose publish failed is retried after its backoff, behind the ones
queued after it, so the order holds until a publish is retried.

`test/bus_relay_test.dart` shows each row: the next relay publishing a queued
run, a stop during the publish recovered under the same id, and two relays on
one lease lock publishing one message at a time in queue order; the rollback is
`test/outbox_transaction_db_test.dart`'s.

### Trace and tenant

The relay records the trace position of the zone `publish` was called in, and
publishes inside that trace, so the bus's `traceparent` header continues the
request that queued the message and a consumer's handling joins it — however
much later, and on whichever node, the relay publishes. A message queued in no
trace is published from the relay's job run.

The run records the tenant in context (`TomTenantContext.currentId`), as the
outbox's do, and is filed under `runIdOf(id)` — the message id qualified by
that tenant — so two tenants relaying one message id queue two messages. The
scheduler runs the publish inside the run's tenant, so the bus message carries
it in its `tom-tenant` header and the consumer handles it in that tenant
(`tom_core_message_bus` [message_bus.md](../../tom_core_message_bus/doc/message_bus.md#the-tenant)).
A suspended tenant's queued messages are held and a removed tenant's cancelled,
like every run of the job queue ([tenancy.md](tenancy.md#suspending-a-tenant)).

### Bus relay failure keys

| Key | Raised when |
| --- | --- |
| `messaging.bus_relay.closed` | `publish` on a closed relay; a `TomMessagingException`, before anything is queued |

## Failure Reporting

Two channels, deliberately not overlapping:

- **`outbox.receipts`** — a broadcast stream of every delivery that reached a
  transport, including partial ones and discards.
- **The scheduler's `TomJobAlertSink`** — every failure, with the attempt
  number, the retry decision, and the run whose payload is the message.

Failures are *not* on the receipt stream. Emitting them on both would make "how
many times did this fail" a question with two answers.

## Tracing

With a tracer installed (`TomTracing`; a server installs one when `tracing` is
on, see [tracing.md](tracing.md)) the outbox carries a trace from the work that
queued a message to its delivery, however much later and on whichever node that
runs.

| Span | Span kind | When | Attributes |
| --- | --- | --- | --- |
| `outbox send` | producer | `TomMessageOutbox.send` queues the message | `messaging.system` (`tom_outbox`), `messaging.operation.type` (`send`), `messaging.destination.name` (the outbox's job name), `messaging.message.id` |
| `outbox deliver` | consumer | the delivery job run hands the message to its transport | the same, with `messaging.operation.type` `process`, and `tom.job.run_id` |

`send` writes the producer span's `traceparent` (and `tracestate`) into
`TomMessage.headers` before the message is stored, so the header travels with
the queued message. The delivery parses it and continues it: `outbox deliver`
is a child of `outbox send`, in the trace of the request that queued the
message. A message queued outside any trace carries no header, and its delivery
is a step of the job run's own trace (`job messaging.outbox`). The transport
call the delivery makes — an SMTP conversation, a webhook POST through
`TomResilientClient` — runs inside the delivery span.

The header is part of the stored message, so an email carries it to whoever
reads its source. A webhook does not post it: `TomWebhookTransport` leaves
`traceparent` and `tracestate` out of the call and propagates the call's own
client span (see [Headers, and who wins](#headers-and-who-wins)). With tracing
off the message is queued unchanged.
<!-- pinned: test/tracing_test.dart › carries the trace that queued it to its delivery -->

## Wiring a Server

```dart
final settings = TomSmtpSettings.fromConfiguration(config);
final router = TomMessageRouter([
  settings == null ? const TomNoOpMessageTransport() : TomSmtpTransport(settings),
]);

final outbox = TomMessageOutbox(
  router: router,
  store: myDurableJobStore,          // the same store the app scheduler uses
  onAlert: myAlertSink,
)..start();

await outbox.send(TomMessage.email(
  to: [TomRecipient('ops@example.com')],
  subject: 'Nightly build failed',
  text: 'See the attached log.',
));
```

`send` returns as soon as the message is durably queued, answering `true` — or
`false`, without queueing anything, when the store already holds a run for the
message's id. `sendNow` queues and
then ticks immediately, for a case where a fifteen-second tick interval is felt
by a human staring at an inbox — a password reset, say. A failure still retries
on the queue exactly as `send` would; the only difference is that the first
attempt does not wait.

`tick()` is a *completed* pass: it returns once every message it picked up has
been through a transport and its outcome has been recorded — delivered,
scheduled for retry, or failed for good. (It does not mean the queue is empty; a
pass claims at most `maxRunsPerTick` messages, so a backlog takes several.) That
is what makes `await outbox.tick(); expect(transport.count, 1)` true on the very
next line, and what lets a shutdown path empty the queue before it closes. It
costs nothing at run time: the scheduler's own pass still *starts* its runs and
returns, so one slow relay handshake never holds up the next window — the outbox
composes `TomScheduler.tick()` with `TomScheduler.drain()` to get both
properties at once.

`outbox.close()` stops delivery and closes the scheduler, completing once the
scheduler's leases are released and the receipt stream is closed. It leaves the
router open: a router shared with the rest of the application must not be torn
down because the outbox stopped.

A `send` after `close()` throws `messaging.outbox.closed`, a
`TomMessagingException`: the message is not queued, and nothing is written to
the store. `start()` after `close()` throws the same.

### The outbox and readiness

`start()` registers the outbox in `TomMessageOutbox.started`, the outboxes of
this isolate that were started and not yet closed; `close()` removes it. The
framework readiness check behind `GET /ready` (see
[healthcheck.md](healthcheck.md#the-framework-readiness-checks)) asks each of
them whether it is delivering: an outbox whose scheduler stopped makes the
server not ready. An outbox that was never started is not checked — it is one a
test or a tool drives with `tick()`.

`oldestWaitingSince()` answers since when the oldest message that is due and not
yet taken for delivery has been waiting, or `null` when none waits. The
readiness check compares it against its `maxOutboxWait` only when that is set,
which it is not by default: every node delivers from the same queue, so a
backlog behind a slow relay would take every node out of the load balancer at
once. The same figure is the kernel scheduler's `tom_job_backlog_age_seconds`
for the job `messaging.outbox`, which is where an alert on a backlog belongs.

## Messages per Tenant

In a multi-tenant deployment (see [tenancy.md](tenancy.md)) the outbox keeps
each message with the tenant it was sent for:

- **`send` queues the message for the tenant in context.** The outbox's run
  records `TomTenantContext.currentId` as its tenant, so the message carries it
  through the durable queue and across a restart, and is filed under
  `runIdOf(message.id)` — the message id qualified by the tenant — so two
  tenants sending one message id send two messages, each once.
- **The tenant's lifecycle holds it.** A suspended tenant's messages wait in
  the queue until it is resumed, and a removed tenant's are cancelled — the job
  queue's tenant gate and `cancelTenantRuns`
  ([tenancy.md](tenancy.md#suspending-a-tenant)).
- **Delivery runs inside that tenant.** The scheduler runs the run's body back
  inside its tenant, so a transport reading `TomTenantContext.currentId` at
  `send` time sees the tenant the message was composed in — which is how a
  transport chooses a per-tenant sending identity, a sender address or a
  carrier account, without a tenant field on `TomMessage`.
- **Receipts and correlations name it.** Every `TomDeliveryReceipt` the outbox
  publishes on `receipts` carries `tenant` (`TomDeliveryReceipt.forTenant`), and
  the `TomDeliveryCorrelation` it records for a later delivery report carries it
  too, in `tom_delivery_report.tenant`.

The outbox's queue is the framework's job queue, which is deployment-wide: one
table holds every tenant's messages, and the tenant travels with each run. Under
`schema` tenancy a `send` inside a transaction writes that row over the tenant's
connection, into the base table, so it commits with the tenant's business
writes — see [Queueing Inside a Transaction](#queueing-inside-a-transaction).

## Application Email: A Template Key, Not a Body

Everything above answers "send these bytes to this address". `TomEmailService`
answers "send *the password-reset mail* to this user, in their language".

Without that second layer, every caller composes its own subject and body —
which puts user-facing text into Dart string literals, in direct violation of
the rule the rest of the framework keeps, and makes each caller re-derive
recipient formatting, sender identity and the locale to render in. The transport
being good makes this worse rather than better: it is attractive enough to call
directly, and every direct call site is a place the rule is quietly broken.

So `TomEmailRequest` has **no subject and no body field**. It names a template
and supplies values:

```dart
final emailService = TomEmailService(outbox: outbox, texts: texts);
TomBean.withType<TomEmailService>(emailService);

await emailService.send(TomEmailRequest.toPrincipal(
  templateKey: 'email.password_reset',
  principal: principal,
  parameters: {'firstname': principal.user.firstname, 'link': resetUrl},
  messageId: 'reset-$resetToken',
));
```

There is no way to spell a literal subject through this API, which is the point:
a rule the type system enforces needs no reviewer to remember it.

### The three sub-keys

A template key resolves three resources:

| Sub-key | Required | Becomes |
| --- | --- | --- |
| `.subject` | yes | the subject line |
| `.text` | yes | the `text/plain` body |
| `.html` | no | the `text/html` alternative |

```yaml
email:
  password_reset:
    subject: "Reset your password, ${firstname}"
    text: "Open ${link} to choose a new password."
    html: "<p>Open <a href=\"${link}\">this link</a>.</p>"
```

The asymmetry is deliberate. Not every mail has markup, so a missing `.html` is
an ordinary template rather than a fault. But a mail with *no plain-text part* is
a deliverability problem — spam filters score it down and text-only clients
render nothing — so `.text` is required rather than merely preferred. When both
are present the bodies are ordered plain-text first, HTML last, and
`TomMimeEncoder` builds the `multipart/alternative` part from them.

### Locale comes from the recipient, not the process

Templates resolve through `TomLocalizedTextResources` (see `doc/resources.md`),
which holds one bundle per locale and picks by argument rather than by installed
singleton — because a server is answering a German user and an English one in the
same event loop. `TomEmailRequest.toPrincipal` derives the locale from the
principal's stored language, falling back to the device's and then to the bundle
set's default.

### Sentences a mail includes only sometimes

A digest that mentions an overdue count *when there is one* cannot express that
in a single template. Rather than reintroducing conditionals into the resource
format — which is how a template engine starts — the optional sentence is a
resource key of its own, resolved separately and passed in as a parameter:

```yaml
email:
  ops_digest:
    text: |
      You have {openCount} open item(s).
      {overdueLine}
    overdue_line: |
      {overdueCount} of them are past their due date.
```

```dart
final parameters = {
  'openCount': summary.openCount,
  'overdueLine': summary.overdueCount == 0
      ? ''
      : emailService.requiredText(
          'email.ops_digest', 'overdue_line',
          locale: locale,
          parameters: {'overdueCount': summary.overdueCount},
        ),
};
```

`requiredText` rather than `TomLocalizedTextResources.textOrNull` so a fragment
nobody wrote fails the send exactly as a missing subject does — one failure mode
for one class of fault, instead of the optional sentence being the one part of a
mail that can silently render empty.

Resolve fragments **fully**, with their own parameters, before passing them in.
Substitution is a single pass over the parameter map, so a fragment inserted with
`{overdueCount}` still in it would be substituted or not depending on map order.

`advanced_ops_server`'s morning digest is the worked example
(`jobs/digest_service.dart`, `assets/text_en.yaml`, `assets/text_de.yaml`).

#### The message says which language it is in

`render` puts a `Content-Language` header on every message, naming the bundle
that **answered** rather than the locale that was asked for
(`TomLocalizedTextResources.resolveLocale`). The two differ exactly when the
fallback chain did something: a request for `fr` against a set that carries none
is labelled `en`, because that is what the recipient receives, and echoing the
request would put `fr` on a message anyone can see is English.

The tag is written the way a header spells it — `de-AT`, not the internal
`de_AT`. A `Content-Language` the caller passes in `TomEmailRequest.headers`
wins, because a deployment assembling one message from several bundles knows
something the resolver cannot.

### Lists a mail renders a variable number of

The other half of "a template has no control flow". A conditional sentence is a
fragment resolved separately; a list is `requiredList`, which joins with the
separators the bundle gives for the recipient's locale:

```yaml
messaging:
  list:
    separator: ", "
    last: " and "
```

```dart
final parameters = {
  'overdueTitles': emailService.requiredList(
    overdue.map((task) => task.title),
    locale: locale,
  ),
};
```

Three items render `Alpha, Beta and Gamma`; two render `Alpha and Beta`; one
renders itself and consults no separator at all, so a deployment that never
joins more than one never has to supply the keys. An empty list is the empty
string rather than a failure — a caller that needs "you have nothing
outstanding" is in the *conditional* case, not the list case, and renders that
sentence as its own key.

**The separators have no Dart default.** `", "` and `" and "` are English:
German wants `" und "`, French `" et "`, and a locale that draws no distinction
sets both keys to the same value. A framework that routes every user-facing
string through a bundle cannot make these the two it writes in code, so a bundle
missing them fails the send naming `messaging.list.last` — exactly as a missing
subject does.

`requiredList` joins strings and substitutes nothing, so resolve the items
fully before passing them in, for the same reason fragments must be.

### A missing key fails before anything is queued

`render` raises `TomMessagingException` when `.subject` or `.text` does not
resolve, and `send` calls `render` before touching the outbox. So a template
nobody wrote produces an error the *caller* sees, not a queued mail with an empty
subject that a *recipient* sees.

This is the one place the framework departs from
`TomTextResourceProvider.getText`'s key-as-fallback. A button reading
`two_factor.enrol.submit` is ugly, unmistakable, and gets fixed; a subject line
reading `email.password_reset.subject` has already been read by the user by the
time anyone notices.

### Always through the outbox

`send` hands the rendered message to a `TomMessageOutbox`, never to a transport.
Retry, backoff, permanence classification, one-delivery-per-message and failure
alerting already exist there, correctly, on the kernel's job scheduler. A service
that reached past it would either lose mail on a transient relay failure or grow
a second retry mechanism beside the working one.

`TomEmailRequest.messageId` is the outbox's idempotence key: two sends of a
request carrying the same id are one queued message. Supply one for anything a
caller might retry without knowing whether the first attempt landed — a reset
keyed by its token, an invoice keyed by its number.

### Email request failure keys

`TomMessagingException`s thrown while the request is composed, before
anything is rendered or queued.

| Key | Raised when |
| --- | --- |
| `messaging.email.template.empty` | `TomEmailRequest` is built with an empty template key |
| `messaging.email.recipients.empty` | `TomEmailRequest` is built with an empty `to` list. Carries `templateKey` |
| `messaging.email.principal.no_address` | `TomEmailRequest.toPrincipal` is given a principal whose `TomUser.email` is null or blank. Carries `templateKey` and `username` |

## Application SMS: The Same Rule, Plus a Length

`TomSmsService` is to SMS what `TomEmailService` is to mail, and deliberately so:
`TomSmsRequest` has **no text field**, for the same reason `TomEmailRequest` has
no subject field. A request type that cannot express a literal is a resource rule
the compiler enforces rather than one a reviewer has to remember.

One sub-key instead of three. An SMS has a body and nothing else, so
`<templateKey>.text` is the whole template — no subject to omit, no HTML
alternative to offer.

```dart
await smsService.send(TomSmsRequest.toPrincipal(
  templateKey: 'sms.two_factor',
  principal: principal,
  parameters: {'code': code, 'minutes': 5},
  messageId: 'two-factor-$challengeId',
));
```

```yaml
sms:
  two_factor:
    text: "Your code is ${code}. It expires in ${minutes}m."
```

What `render` hands back is a plain
[`TomMessage.sms`](#composing-one) — the resolved text, the request's
recipients, and `TomSmsRequest.from` as the sender id. Past that point a
templated SMS and a hand-composed one are indistinguishable, so the outbox, the
transport and the receipt need to know nothing about templates.

### The shared base

`TomEmailService` and `TomSmsService` both extend
`TomTemplatedMessageService<R>`, which owns `send`, `sendNow` and
`requiredText`; a subclass supplies only `channelName` and `render` (and, for a
channel whose transport takes one recipient per message — SMS, push —
`renderEach`, which splits a request into one message per recipient). So the two
services are not merely alike — the shared parts are the same code.

That matters because the repeated parts *are* the rule: resolve through resource
keys, fail loudly before anything is queued, hand the result to the outbox rather
than to a transport. A convention re-implemented per channel drifts invisibly — a
third channel resolving through `TomLocalizedTextResources.textOrNull` instead of
`requiredText` would silently gain the key-as-fallback behaviour messaging
deliberately does not want.

`channelName` exists so a missing SMS template raises
`messaging.sms.template.missing` rather than reporting itself as an email fault
and sending whoever is on call to the wrong bundle.

The conditional-fragment technique described under
[Sentences a mail includes only sometimes](#sentences-a-mail-includes-only-sometimes)
is inherited rather than reimplemented, and the single-pass substitution caveat
applies unchanged.

### Two caps, deliberately

| Cap | Where | Applies to |
| --- | --- | --- |
| `TomSmsGatewaySettings.maxSegments` | deployment configuration (`smsMaxSegments`, default `3`) | every message reaching the transport, including ones composed elsewhere |
| `TomSmsService.maxSegments` | the service, `null` by default | messages this application composes |

The service cap is `null` rather than a number because two defaults that
disagree produce a message refused by whichever is stricter and reported by
whichever the operator did not set. An application sets it when its own traffic
warrants something tighter — a two-factor code has no business being two
segments long, whatever the deployment permits in general.

`TomSmsService.segmentationOf(request)` renders and measures without sending or
capping, for a preview screen or a test that wants to assert what a template
costs. It deliberately does not throw: a measurement used to *decide* whether a
message is too long cannot be one that raises when it is.

### Addressing a principal

`TomSmsRequest.toPrincipal` prefers `TomUser.mobile` and falls back to
`TomUser.phone`. The fallback earns its place — many directories hold one number
in whichever field the import happened to fill — and so does the ordering: a
landline that silently swallows a two-factor code is a support call nobody can
diagnose.

A principal reachable by neither raises at composition, where the caller still
knows *which user* it was reaching. A transport discovering it later can only
report that a number was empty.

### SMS request failure keys

`TomMessagingException`s thrown while the request is composed or rendered, so
none of them becomes a queued message somebody pays for.

| Key | Raised when |
| --- | --- |
| `messaging.sms.template.empty` | `TomSmsRequest` is built with an empty template key |
| `messaging.sms.recipients.empty` | `TomSmsRequest` is built with an empty `to` list. Carries `templateKey` |
| `messaging.sms.principal.no_number` | `TomSmsRequest.toPrincipal` is given a principal with neither a mobile nor a phone number. Carries `templateKey` and `username` |
| `messaging.sms.too_long` | `render` (and so `send`) produces a text that needs more segments than `TomSmsService.maxSegments`. Carries `templateKey`, `segments` and `maxSegments`. Not raised when the service cap is `null`; the transport's own cap still applies later, under the same key |

## Application Push: Title and Body

`TomPushService` is the third subclass of `TomTemplatedMessageService`, with its
own sub-keys — `title` and `body`, both required, as a mail's subject and text
are. `TomPushRequest` has no title or body field, and carries a `data` map for
the app beside the template parameters.

```dart
await pushService.send(TomPushRequest(
  templateKey: 'push.task_assigned',
  to: [for (final token in deviceTokensOf(user)) TomRecipient(token)],
  locale: TomTextLocale.fromPrincipal(principal),
  parameters: {'task': task.title},
  data: {'taskId': task.id},
));
```

```yaml
push:
  task_assigned:
    title: "New task"
    body: "${task} is yours."
```

There is no `toPrincipal`: a user's device tokens are registered by the app, one
per installation, and the framework keeps no register of them. What `render`
hands back is a plain [`TomMessage.push`](#push-two-vendors-and-a-mapping).

### Push request failure keys

| Key | Raised when |
| --- | --- |
| `messaging.push.template.empty` | `TomPushRequest` is built with an empty template key |
| `messaging.push.recipients.empty` | `TomPushRequest` is built with an empty `to` list. Carries `templateKey` |
| `messaging.push.template.missing` | `render` finds no `title` or `body` for the template in the requested locale or the default. Carries `templateKey` and `resourceKey` |

## Verification

Thirteen suites cover the module: six split along the same seam this document
is — the substrate below the services, and the templated layer above it — one
pinning the error vocabulary, two for delivery reports, two for the inbox, and
two for the bus relay.

`test/messaging_error_keys_test.dart` pins the module's error vocabulary: each case reaches a raise with a real input and asserts the exact key, so a key the module stops raising, or raises for a different condition, fails by name. None needs a database.

`test/messaging_test.dart` covers the substrate — the message shape and its
JSON round-trip, the MIME document, the router, the three stand-in transports,
the SMTP line protocol under each security mode, the transient/permanent
classification described in
[The One Distinction a Transport Must Get Right](#the-one-distinction-a-transport-must-get-right),
and the outbox's queueing and retry. `test/sms_transport_test.dart` covers the
gateway: the field mapping, the two layers of classification, and each branch a
real gateway would need a bad number or a rate limit to produce.
`test/push_transport_test.dart` covers push: the FCM, APNs and field-mapped
encodings and each vendor's error codes in its documented format, both
credentials' signatures verified against the matching public key and their
caching against a fixed clock, the credential refresh-and-retry, and one HTTP/2
connection carrying two notifications to a local server.
`test/email_service_test.dart`, `test/sms_service_test.dart` and
`test/push_service_test.dart` cover the templated services — sub-key resolution, the locale a request selects, the
failure that fires before anything is queued, and the segment budget. What that
locale then *resolves* against is the resources module's rule, pinned in
`test/resources_test.dart`; both suites render against the same fixture.

`test/delivery_report_test.dart` covers delivery reports: the states, the
correlation index, the outbox remembering a carrier id, the field mapping, the
declared route, and the endpoint gated by a `TomSharedSecretCallbackVerifier` —
each refusal and each answer a carrier acts on.
`test/delivery_callback_verifier_test.dart` (DV-1 to DV-11) covers the
verifiers: the shared secret; Twilio's signature against Twilio's own worked
example (auth token `12345`, signature `L/OH5YylLD5NRKLltdqwSvS0BnU=`), a
tampered form parameter, a proxy's `publicUrl` and a URL with or without its
port, and a JSON callback's `bodySHA256`; Vonage's signature against the vectors
of Vonage's own Ruby SDK for all five methods, the age limit, and a receipt
posted as JSON; an empty secret refused; and the endpoint end to end, recording
a signed Twilio form callback and a signed Vonage receipt and refusing a
tampered and a replayed one.
`test/delivery_suppression_test.dart` (DS-1 to DS-17) covers acting on reports:
the Twilio and Vonage presets against the carriers' documented sample callbacks
— states, recipients, codes read as failure, expiry or unknown, and Vonage's
zone-less timestamp as UTC; bounces read as failures; the list's normalised keys
and release; which reports suppress and which do not; the router leaving
suppressed recipients out, or sending nothing; and end to end, a Twilio failure
report suppressing the address so that the next message is not sent, while an
expiry suppresses nothing; and a SQL list over an unregistered data source
refused. `test/delivery_suppression_db_test.dart` (DSD-1 to DSD-4,
`@Tags(['db'])`) runs `TomSqlSuppressionList` and the correlation's addresses
and code against MariaDB and PostgreSQL, writing on one instance and reading on
another.

`test/inbox_test.dart` holds the inbox's contract on `TomMemoryInbox`: a
redelivered message processed once and acknowledged each time, a failing
delivery neither recorded nor acknowledged and then processed on redelivery,
two consumers kept apart, two simultaneous deliveries doing the work once, the
purge by date, and the two refused arguments. `test/inbox_db_test.dart`
(`@Tags(['db'])`, skipped without a database) runs `TomSqlInbox` against
MariaDB or PostgreSQL with a consumer that writes a ledger row in the same data
source: a redelivery charges once, a delivery failing after its write leaves no
row behind, and two simultaneous deliveries charge once.
`test/framework_schema_db_test.dart` compares the table `ensureSchema` creates
with `inboxTable`, and `test/framework_schema_test.dart` the reference
migration.

`test/bus_relay_test.dart` runs the relay against `TomMemoryMessageBus` on a
memory store: a queued message reaching the bus on the next tick, under its id,
key and headers; a message id the relay holds not queued twice; the consumer
running in the trace the message was queued in; a publish the bus refused made
again; and a closed relay refusing to queue (`messaging.bus_relay.closed`).
`test/outbox_transaction_db_test.dart` (`@Tags(['db'])`, skipped without a
database), in the group `the bus relay, on the data source the transaction
writes`, runs it on a `TomSqlJobStore` inside transactions on MariaDB or
PostgreSQL: a rolled-back transaction publishes nothing and leaves no run, a
committed one publishes once. The same file covers the outbox in each row of
the table in [Queueing Inside a Transaction](#queueing-inside-a-transaction).

Four examples run the module end to end.

`example/messaging/messaging_example.dart` is the substrate, in twelve numbered
steps: composing a message and reading its channel; registering a channel the
enum never named; the envelope's three recipient kinds; the
`multipart/alternative` document a text-plus-HTML message produces; capture by
the memory transport; the no-op transport's `discarded` outcome; routing by
channel; the permanence marker deciding whether the scheduler gives up;
`send` returning before delivery; two sends sharing one run; the file
transport's output; and settings resolved from configuration.

`example/messaging/messaging_templated_example.dart` is the layer above it,
also in twelve steps: a request that carries a template key rather than a body;
the three sub-keys of an email; the same key rendered in `de`, and a key the
`de` bundle lacks falling back rather than rendering blank; a missing sub-key
naming the exact resource key it wanted; `toPrincipal` deriving address,
display name and locale; the single sub-key an SMS has; one accented character
moving a message from GSM-7 to UCS-2 and halving the room in a segment; the
service cap refusing an over-long message at render; both services queueing on
one outbox; one tick delivering both; a gateway accepting a submission and its
id arriving back on the receipt; a request to two numbers becoming one message
per number, the dead one failing alone while the other is delivered under its
own carrier id; and a rate limit thrown for retry instead.

`example/messaging/sms_gateway_presets.dart` is the third, in seven steps: a
worked `TomFieldMappedSmsProtocol` for Twilio, Vonage and MessageBird, each
decoded against a sample answer in that vendor's documented shape — an
acceptance and a refusal apiece — and closing on the case that makes the other
six worth something, a mapping pointed at a field the answer does not have,
which must read as a refusal rather than as a success.

`example/messaging/inbox_example.dart` is the fourth, in six steps on
`TomMemoryInbox`: a first delivery processed and acknowledged; its redelivery
skipped and acknowledged; a delivery whose work fails, neither recorded nor
acknowledged, then processed on redelivery; a second consumer processing the
same message once of its own; two simultaneous deliveries doing the work once;
and the purge of records older than a cut-off. `test/examples_test.dart` runs
it and requires its six steps.

```bash
dart run example/messaging/messaging_example.dart
dart run example/messaging/messaging_templated_example.dart
```

`test/messaging_test.dart` runs both under precisely those commands and requires
each to exit 0 having printed all twelve of its steps, so the transcripts in the
files are what the module currently does rather than what it did when they were
written. Their expectations are written through the shared
`example/_support/check.dart`, which throws rather than asserting — see
[A green run is a verification](../README.md#a-green-example-run-is-a-verification)
for why, and for the suite that holds that line across every example. A second
test per example requires these two in particular to keep using it.

Neither example opens a socket. The templated one drives a real
`TomSmsTransport` through the injectable channel described in
[Describing a gateway](#describing-a-gateway), against a client whose answers
are scripted — which is the only way steps 11 and 12 can show an
invalid-number rejection and a rate limit at all, since a real gateway will not
produce either on demand.

`test/structured_logs_readiness_test.dart`, in the group `framework readiness`,
covers `TomMessageOutbox.started` — an outbox registered by `start()` and gone
after `close()` — and `oldestWaitingSince()`, through the readiness check that
reads them: a stopped scheduler is not ready, and a message waiting past
`maxOutboxWait` is not ready either.

## Core Components

- **`TomMessage` / `TomRecipient` / `TomRecipientKind` / `TomMessageBody` /
  `TomAttachment` / `TomMessageChannel`** — the composed message and its JSON
  round-trip.
- **`TomMessageTransport` / `TomDeliveryReceipt` / `TomDeliveryOutcome` /
  `TomDeliveryException` / `TomPermanentDeliveryException` /
  `TomTransientDeliveryException`** — the delivery contract and its classified
  failures.
- **`TomMessageRouter`** — channel → transport.
- **`TomMemoryMessageTransport` / `TomNoOpMessageTransport` /
  `TomFileMessageTransport`** — delivery without a network.
- **`TomSmtpTransport` / `TomSmtpSettings` / `TomSmtpSecurity` /
  `TomSmtpConnection` / `TomSocketSmtpConnection` / `TomSmtpReply`** — real
  delivery, with the wire behind an interface.
- **`TomSmsTransport` / `TomSmsGatewaySettings` / `TomSmsAuthScheme`** — real
  delivery over an HTTP gateway, with the connection behind an injectable seam.
- **`TomSmsGatewayProtocol` / `TomFieldMappedSmsProtocol` / `TomSmsSubmission` /
  `TomSmsGatewayRequest` / `TomSmsGatewayAnswer` / `TomSmsBodyFormat`** — the
  vendor mapping, and the values it maps between.
- **`TomSmsSegmentation` / `TomSmsEncoding`** — GSM 03.38 length arithmetic.
- **`TomWebhookTransport` / `TomWebhookSettings`** — real delivery over HTTP:
  `TomMessage.toJson()` POSTed to the URL that addresses the message, one
  endpoint per message, classified by HTTP status alone.
- **`TomPushTransport` / `TomPushProtocol` / `TomFcmPushProtocol` /
  `TomApnsPushProtocol` / `TomFieldMappedPushProtocol`** — real delivery to
  device tokens, with FCM and APNs written down and any other service described
  by field paths.
- **`TomPushCredential` / `TomFcmServiceAccountCredential` /
  `TomApnsProviderToken` / `TomStaticPushCredential`** — the bearer token, minted
  and refreshed.
- **`TomPushExchange` / `TomHttp1PushExchange` / `TomHttp2PushExchange` /
  `TomPushSubmission` / `TomPushGatewayRequest` / `TomPushGatewayResponse` /
  `TomPushGatewayAnswer`** — the wire by HTTP version, and the values a protocol
  maps between.
- **`TomMimeEncoder`** — the RFC 5322 / MIME document.
- **`TomMessageOutbox` / `tomOutboxJobName`** — the durable send queue.
- **`TomBusRelay` / `tomBusRelayJobName`** — the transactional outbox for a
  `TomMessageBus`: a publish queued in the caller's transaction, published
  after the commit.
- **`TomTemplatedMessageService`** — the template-key rule every channel shares.
- **`TomEmailRequest` / `TomEmailService`** — resource-keyed application email,
  rendered in the recipient's locale and queued on the outbox.
- **`TomSmsRequest` / `TomSmsService`** — the same for SMS, plus the segment
  budget.
- **`TomPushRequest` / `TomPushService`** — the same for push: a title, a body
  and a data map.
- **`TomDeliveryReport` / `TomDeliveryState` / `TomDeliveryCorrelation`** — what
  a carrier says became of a message after accepting it, and the row that ties
  its id back to the message.
- **`TomDeliveryReportStore` / `TomMemoryDeliveryReportStore` /
  `TomSqlDeliveryReportStore`** — the correlation index, in memory and in a
  table.
- **`TomDeliveryReportProtocol` / `TomFieldMappedDeliveryReportProtocol` /
  `TomDeliveryCallback`** — the carrier's callback shape, described rather than
  coded.
- **`TomDeliveryReportService` / `TomDeliveryReportServer` /
  `TomDeliveryReportEndpoint`** — the inbound route, and the static
  configuration behind it.
- **`TomDeliveryCallbackVerifier` / `TomDeliveryCallbackRequest` /
  `TomSharedSecretCallbackVerifier` / `TomTwilioCallbackVerifier` /
  `TomVonageCallbackVerifier` / `TomVonageSignatureMethod` /
  `tomConstantTimeEquals`** — what gates that route: a shared secret, or
  Twilio's or Vonage's request signature.
- **`TomInbox` / `TomInboxOutcome` / `TomInboxException`** — the idempotent
  receiver: a message a broker delivers more than once is processed once.
- **`TomMemoryInbox` / `TomSqlInbox` / `TomInboxRow` / `inboxTable` /
  `inboxTableDdl` / `defaultInboxTable`** — the inbox in memory and in a table
  written in the consumer's own transaction.
- **`TomMessagingException`** — the module's base error.

## Not in This Framework

Four things a reader might reasonably come here looking for are **not coming**,
and this section says so rather than leaving them on a list that reads as a
schedule. Each names who owns the concern and what to build it with, because a
non-goal that names no alternative is a refusal rather than an answer.

The notification model — which events notify, who receives them, and on which
channels each user wants them — is not among them, and is not in this module
either: it is the [notifications module](notifications.md), built on this one's
open channel value and idempotent outbox, and unknown to it.

### A templated service for webhook

**A webhook payload has no reader and no locale, so there is nothing to
template.** `TomTemplatedMessageService` exists to keep user-facing prose out of
Dart and resolve it in *the recipient's* language; a webhook's recipient is a
program, and the payload is `TomMessage.toJson()` — the message's own structured
representation, chosen precisely so that what an endpoint receives and what a
queued message *is* cannot drift apart. Routing that through a resource bundle
would mean resolving a locale for a consumer that has none.

An application that does want prose in a webhook — a chat-service hook that
posts a sentence — composes it the ordinary way and puts it in a body part. The
templating rule is about *user-facing* text, and that text is user-facing when it
reaches the chat client, not when it crosses the HTTP boundary.

#### One service per channel

Each channel that does want templating gets its own subclass **rather than a
generalised one**, and the instruction is worth stating because the tempting
refactor is exactly wrong. The three services differ in one thing:

| Service | Sub-keys | Extra rule |
| --- | --- | --- |
| `TomEmailService` | `subject`, `text`, `html` | HTML body is optional and goes last, matching `multipart/alternative` |
| `TomSmsService` | `text` | a segment budget, refused at render |
| `TomPushService` | `title`, `body` | a data map for the app beside the parameters |

Everything else — `send`, `sendNow`, `requiredText`, the fail-before-queueing
order — is already shared by the base. So a "generalised" service would
parameterise the sub-key set and the message shape, which is to say *the only
thing that distinguishes one channel from another*, and leave the shared part
exactly as shared as it already is. It would buy nothing and cost the compiler
its ability to say that an email request has no `text` field to write a literal
into.

### Markup in templates

**A template resolves to a string, and a template *language* is not coming.**
Conditionals, loops and partials are not offered, and the reason is what a
template engine costs rather than what it would take to write: its own escaping
rules, its own injection surface between a resource bundle and an HTML body, its
own error reporting for a template that parses but means nothing, and a second
language for a translator to learn before they can change a sentence.

Both cases that want one are answered without it, and both keep every string in
the bundle — which is the property that matters for translation:

| Case | Answer |
| --- | --- |
| A sentence included only sometimes | The caller resolves it as its own key through `requiredText` and passes the result in — see [Sentences a mail includes only sometimes](#sentences-a-mail-includes-only-sometimes) |
| A variable number of items | `requiredList` joins them with separators from the bundle — see [Lists a mail renders a variable number of](#lists-a-mail-renders-a-variable-number-of) |

The cost is real and is worth naming: the *structure* of a message lives in Dart
rather than in the bundle, so a translator can change the words and not the
shape, and a newly conditional sentence needs a code change. That is the trade,
and it is the right way round — a translator changing wording is the frequent
act, and a bundle that can change a message's shape is a bundle that can break
it.

### DKIM signing

**`TomSmtpTransport` requires a relay that signs.** It writes the RFC 5322
document to the socket exactly as `TomMimeEncoder` produced it: there is no
`DKIM-Signature` header, no key, and no other outbound authentication beyond
what the relay performs on the framework's behalf. That is a **requirement on
the deployment**, not an observation about the code — a deployment that sends
directly to destination MX hosts, or relays through something that does not
sign, must sign elsewhere.

**The framework cannot tell you that you got this wrong.** Unsigned mail is a
*deliverability* problem rather than an error: the destination accepts it, the
conversation ends `250`, the receipt says delivered — and the message is filed
as spam. There is no failure for the transport to classify, no status for a
delivery report to carry, and nothing in this module that could ever notice. A
requirement nobody can detect the violation of has to be written down, which is
why this is here rather than in a list of things not yet done.

#### The seam is already there

Signing needs no new API, and a deployment that must do it does not fork the
transport. `TomSmtpTransport` takes its encoder as a constructor argument:

```dart
class SigningMimeEncoder extends TomMimeEncoder {
  SigningMimeEncoder(this._signer);

  final DkimSigner _signer;

  @override
  String encode(TomMessage message) => _signer.sign(super.encode(message));
}

TomSmtpTransport(settings, encoder: SigningMimeEncoder(signer));
```

`encode` returns the whole document, and a `DKIM-Signature` header is prepended
to it — so the override is the natural shape, and `super.encode` keeps every
other header this module is responsible for.

What the framework does not ship is the *signer*. Canonicalising the headers and
the body to the letter is the whole of DKIM: get `relaxed/relaxed` folding or
the trailing-CRLF rule wrong and the signature verifies nowhere, which looks
exactly like not signing at all while costing the work of having signed. That is
worth doing against a real verifier for a concrete consumer, and is not worth
guessing at — the same argument that keeps vendor SMS presets out of the
package.

`TomSmtpSettings` carries no key material for the same reason it carries no
signer.

### Inbound mail

**This module sends, and will not receive.** `TomSmtpTransport` speaks the
client half of an SMTP conversation; there is no IMAP or POP3 client, no mailbox
abstraction, and no parser for an inbound message — `TomMimeEncoder` encodes and
never decodes. An application that needs to *read* mail should reach for a
dedicated IMAP package, and nothing here stands in its way.

The asymmetry is not laziness, it is the shape of the problem. Emitting MIME is
a closed problem: the framework chooses the encoding, the boundary, the line
endings and the headers, and `TomMimeEncoder` produces one document it fully
controls. Parsing MIME is an open one, because the input is whatever some other
system sent:

| Reading mail needs | Which is its own problem |
| --- | --- |
| Nested `multipart/*` of arbitrary depth, with malformed boundaries in the wild | A tolerant parser, and a policy for what "tolerant" means |
| Character-set recovery — declared, mis-declared, or absent | Heuristics, and a decision about what to do when they disagree |
| Reply threading over `In-Reply-To` / `References`, which senders mangle | A correlation model this module has no place to put |
| Attachment extraction, including content the sender says is inline | A storage decision, which is `file_storage`'s question and not this module's |

Each of those is a package's worth of work with its own maintenance burden, and
a half-done version of any of them is worse than none: a parser that silently
mis-decodes a character set produces text that *looks* right.

**What is already here and is not this.** The webhook transport is outbound —
the framework POSTs, it does not receive. `TomDeliveryReportService` *is* an
inbound HTTP route, but what arrives on it is a carrier's status about a message
this deployment sent, not a message somebody sent to it; it resolves through a
correlation index, never through a mailbox. `TomInbox` sits on the receiving
side of a message *broker*, not of a mail server: it decides whether a delivery
was processed before, and reads nothing out of a mailbox.

## Not Yet Implemented

- **An expired delivery report re-sends nothing.** A report is recorded and
  published on `TomDeliveryReportEndpoint.reports`; a `failed` one that names a
  dead address suppresses it when a `TomSuppressionList` is wired (see
  [Acting on a failure: the suppression list](#acting-on-a-failure-the-suppression-list)),
  but an `expired` one re-queues nothing, here or in the
  [notifications module](notifications.md) — whether a re-send is worth paying
  for is policy. Every message the notifications module renders carries its
  `notificationType`, `notificationId` and `recipientId` in its metadata, so a
  consumer of the reports can lead one back to the notification.
  <!-- unpinned: absence — nothing re-sends on an expired delivery report -->
- **SMS vendor presets in `lib/`.** Deliberate, not missing:
  `example/messaging/sms_gateway_presets.dart` carries worked mappings for three
  named vendors, and none of them is exported as library API — see
  [Describing a gateway](#describing-a-gateway) for the argument, and
  [Why these two ship and no SMS vendor does](#why-these-two-ship-and-no-sms-vendor-does)
  for the push protocols that are the exception.
  <!-- unpinned: decision — presets live in an example by design -->

## Dependencies

| Dependency | Kind | Imported by | For |
| --- | --- | --- | --- |
| `dart:async` | dart | 9 of 25 files | `Future`, `FutureOr`, `Stream`, `StreamController`, `unawaited` |
| `dart:convert` | dart | 10 of 25 files | `Encoding`, `LineSplitter`, `base64`, `json`, `jsonDecode`, `jsonEncode` |
| `dart:io` | dart | `message_transport.dart`, `push_transport.dart`, `smtp_transport.dart` | `Socket` / `SecureSocket` |
| `dart:math` | dart | `bus_relay.dart`, `mime_encoder.dart` | `Random`, `min` |
| `dart:typed_data` | dart | `message.dart`, `push_transport.dart` | `Uint8List`, `BytesBuilder` |
| `async` | package | `smtp_transport.dart` | `StreamQueue` drives the SMTP line protocol |
| `crypto` | package | `delivery_callback_verifier.dart`, `webhook_signing.dart` | `Hmac`, `md5`, `sha1`, `sha256`, `sha512` — the carriers' callback signatures, Twilio's `bodySHA256` and the webhook signature |
| `dart_jsonwebtoken` | package | `push_transport.dart` | ES256 signing of the APNs provider token |
| `http` | package | `push_transport.dart`, `webhook_transport.dart` | `Client`, the type of the webhook transport's guarded client; `BaseClient`, through which the FCM credential's token request takes the push transport's exchange |
| `http2` | package | `push_transport.dart` | the HTTP/2 client APNs requires |
| `path` | package | `message_transport.dart` | file naming in `TomFileMessageTransport` |
| `pointycastle` | package | `webhook_transport.dart` | `RSAPublicKey`, an endpoint's encryption key |
| `shelf` | package | `delivery_report_endpoint.dart` | `Request` / `Response`, because a carrier acts on the status code and the pipeline's own envelope would make every refusal a `500` |
| `tom_core_cloud_credentials` | package | `push_transport.dart` | `TomGoogleServiceAccountCredential`, the service-account grant behind `TomFcmServiceAccountCredential` |
| `tom_core_kernel` | package | 20 of 25 files | `TomScheduler`, `TomJobStore`, `TomJobDefinition`, `TomRetryPolicy`, `TomJobAlertSink`, `TomPermanentFailure`, `TomPermanentJobFailure`, `TomCommand`, `TomClosable`, `TomPrincipal`, `TomUser`, `TomBean`, `TomDataSource`, `tomLog`, `TomHeader` / `TomMimeType`, `TomTracing` / `TomSpanKind` / `TomTraceContext` (the outbox's send and delivery spans), and `TomServerChannel` / `TomServerCall` / `TomServerCallSpecs` — the HTTP call layer `TomSmsTransport`, `TomWebhookTransport` and `TomHttp1PushExchange` reach their endpoints through, rather than a raw client; `tomNow` / `tomSystemNow`, the clocks its time reads go through |
| `tom_core_message_bus` | package | `bus_relay.dart` | `TomMessageBus`, `TomBusCodec` and `TomBusException`, the bus the relay publishes to |
| `uuid` | package | `message.dart` | `UuidV4`, for a message id when the caller supplies none |
| [authentication](authentication.md) | module | `webhook_transport.dart` | `TomJwe`, which encrypts a delivery to its endpoint's key |
| [configuration](configuration.md) | module | `sms_transport.dart`, `smtp_transport.dart` | `TomBaseServerConfiguration` |
| [datasources](datasources.md) | module | `delivery_report_sql.dart`, `inbox.dart`, `inbox_sql.dart`, `sql_delivery_report_store.dart`, `sql_suppression_list.dart`, `suppression_sql.dart` | `TomFrameworkTable` — the single declaration the DDL, the statements and the convergence guard all derive from — plus `TomDataSourceInfo`, `TomSchemaProvisioning` and `sqlInstant` |
| [endpoints](endpoints.md) | module | `delivery_report_endpoint.dart` | `tomService` and `TomEndpoint`, the two annotations by which the pipeline discovers the callback route |
| [little_things](little_things.md) | module | `inbox.dart`, `message.dart`, `sql_delivery_report_store.dart`, `sql_suppression_list.dart` | `TomServerException` |
| [object_persistence](object_persistence.md) | module | `inbox.dart`, `sql_delivery_report_store.dart`, `sql_suppression_list.dart` | `TomDbTable` / `TomDbColumn` on the reflected row types the driver maps |
| [resources](resources.md) | module | `email_service.dart`, `push_service.dart`, `sms_service.dart` | `TomLocalizedTextResources` |
| [resources](resources.md) | module | `email_service.dart`, `push_service.dart`, `sms_service.dart`, `templated_message_service.dart` | `TomLocalizedTextResources` and `TomTextLocale`, which `TomTemplatedMessageService` resolves every template through (see `doc/resources.md`) |
| [tenancy](tenancy.md) | module | `sql_delivery_report_store.dart`, `sql_suppression_list.dart` | `TomTenantData`, so a purged tenant's delivery reports and suppressed addresses are deleted |
| [transactions](transactions.md) | module | `inbox.dart` | `TomTransactionManager.runInTransaction`, which holds the inbox's record and the consumer's work in one transaction |
