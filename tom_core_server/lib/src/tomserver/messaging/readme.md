# messaging

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and internal (`publish_to: none`).

Outbound messaging: one channel-neutral message shape, one delivery contract,
and one durable queue — with SMTP, an HTTP SMS gateway, push through FCM, APNs
or a described push service, and an HTTP webhook as the four real
implementations of that contract.

The module is built in four layers, and the file names alone do not say which
layer a file belongs to. From the bottom:

1. **The message** (`message.dart`) — what is sent. A `TomMessage` names
   recipients, bodies, attachments and a *channel*, so the same envelope can be
   an email or an SMS without the caller learning a second API.
2. **The delivery contract** (`message_transport.dart`) — how anything is sent,
   plus the classified failures that decide whether a send is worth repeating.
   This one file also holds the router and the three transports that need **no
   network**, which is the thing its name does not say: a reader looking for the
   in-memory transport will not think to open it.
3. **The real transports** (`smtp_transport.dart`, `sms_transport.dart`,
   `push_transport.dart`, `webhook_transport.dart`) — the four implementations
   that do touch a wire,
   each with the wire itself behind an injectable seam so the protocol is
   testable without a server. The HTTP/1.1 ones send through the kernel's
   `TomServerChannel`, so each call runs under its destination's timeout,
   circuit breaker and bulkhead (the server's `httpClient` key); a delivery
   that the policy abandons is a transient failure the outbox redelivers.
4. **The application layer** (`templated_message_service.dart` and the three
   services on it, plus `outbox.dart`) — resource-keyed templates, a per-channel
   request type, and the queue that makes a send survive a restart.

**This module sends, and will not receive.** There is no IMAP or POP3 client, no
mailbox, and no parser for an inbound message: `TomMimeEncoder` encodes and
never decodes. Emitting MIME is a closed problem — the framework chooses the
encoding, the boundary and the headers — while parsing it is an open one, and
tolerant parsing, character-set recovery, reply threading and attachment
extraction are each a package's worth of work whose half-done version is worse
than none. An application that needs to read mail uses a dedicated IMAP package.

**`TomSmtpTransport` requires a relay that signs.** The document goes to the
socket exactly as the encoder produced it — no `DKIM-Signature`, no key — so a
deployment sending directly to destination MX hosts must sign it. The seam needs
no new API: `encoder:` takes a `TomMimeEncoder`, and a subclass overriding
`encode` to prepend a signature to `super.encode(message)` is the whole of it.
Nothing here can report a violation, because unsigned mail is accepted and then
filed as spam.

**A template resolves to a string, and a template language is not coming.**
Conditionals, loops and partials cost their own escaping rules, their own
injection surface between a bundle and an HTML body, and a second language a
translator must learn before changing a sentence. Both cases that want one are
answered without it: a sentence included only sometimes is resolved as its own
key through `requiredText` and passed in, and a variable number of items is
joined by `requiredList` with separators from the bundle. The cost is that a
message's *structure* lives in Dart rather than in the bundle — which is the
right way round, since a translator changing wording is the frequent act and a
bundle that can change a message's shape is one that can break it.

**A webhook has nothing to template.** `TomEmailService`, `TomSmsService` and
`TomPushService` are the three templated services, each its own subclass rather
than a generalisation of another — but a webhook's recipient is a program and
its payload is `TomMessage.toJson()`, so there is no user-facing prose to
resolve and no locale to resolve it in. Both boundaries are stated under "Not
in This Framework" in `doc/messaging.md`, with the reasoning and the
alternative for each.

**Notifications are a layer above this one.** Which events notify, who
subscribes to them, and through which channels each user wants them is the
`notifications` module (`../notifications/`, see `doc/notifications.md`): it
turns one notification into one message per recipient and chosen channel and
hands each to the outbox. This module does not know that layer exists; it
answers only how a message on a named channel leaves.

**The inbox is the receiving side of a broker, beside the four layers.**
`inbox.dart` and `inbox_sql.dart` hold the idempotent receiver: a consumer of a
message broker hands `TomInbox.process` the message id, its work and its
acknowledgement, and the inbox records the message and runs the work in one
transaction, acknowledges after the commit, and skips a message it recorded
before — so at-least-once delivery is processed exactly once. It knows no
broker; any consumer loop calls it with its own acknowledgement.

**The bus relay is the sending side of a message bus.** `bus_relay.dart` holds
`TomBusRelay`, the transactional outbox for a `TomMessageBus` (the
`tom_core_message_bus` package): `publish` queues the message as a job run in
the caller's database transaction when its store is a `TomSqlJobStore`, and the
relay's scheduler publishes it to the bus after the commit — a rolled-back
transaction publishes nothing, a committed one publishes at least once, under
the queued message id.

`mime_encoder.dart` sits beside the SMTP transport rather than under it: the
RFC 5322 document is a value the encoder produces, not a step of the
conversation, and it is asserted directly by the test suite.

## Key types

### The message

Source: `message.dart`

| Type | What it is |
| --- | --- |
| `TomMessage` | The composed message. `TomMessage.email`, `TomMessage.sms` and `TomMessage.push` are the three factories; `toJson` / `fromJson` are its round-trip. |
| `TomMessageChannel` | A value class with constants, **not** an enum — so a deployment can name a channel this package has never heard of. |
| `TomRecipient` | One addressee. The field is `address`, never `emailAddress`: for SMS it is a phone number, for push a device token. |
| `TomRecipientKind` | To, Cc or Bcc. |
| `TomMessageBody` | One representation of the content. Bodies are ordered least-preferred first, matching MIME's `multipart/alternative`. |
| `TomAttachment` | A file part, optionally inline with a content id. |
| `TomMessagingException` | The module's base error, and the supertype of every delivery failure below. |

### The delivery contract, and delivery without a network

Source: `message_transport.dart`

| Type | What it is |
| --- | --- |
| `TomMessageTransport` | The contract every transport implements: send one message, return a receipt. |
| `TomDeliveryReceipt` | The result of one attempt: the outcome, the far side's id for the message, and the recipients it refused while accepting the others — a partial delivery is a real outcome, and reporting it as either success or failure loses what an operator needs. |
| `TomDeliveryOutcome` | `delivered`, `rejected`, `deferred`, `discarded` or `suppressed` (every recipient on the suppression list, nothing sent). |
| `TomDeliveryException` | The base of the one distinction a transport must get right. |
| `TomPermanentDeliveryException` | Do not retry: retrying cannot change the answer. |
| `TomTransientDeliveryException` | Retry: the same send may succeed later. |
| `TomMessageRouter` | Channel → transport. The only thing that has to know which transport serves `email`. Given a `TomSuppressionList`, it leaves suppressed recipients out of every send. |
| `TomMemoryMessageTransport` | Records what it was asked to send. What a test asserts against. |
| `TomNoOpMessageTransport` | Accepts and discards — how a deployment says "this channel is not configured" without failing to start. |
| `TomFileMessageTransport` | Writes each message to a file, for a developer who wants to *read* what would have been sent. |

### SMTP

Source: `smtp_transport.dart`

| Type | What it is |
| --- | --- |
| `TomSmtpTransport` | Real email delivery. Drives the conversation through the interface below, never a socket directly. |
| `TomSmtpSettings` | Host, port, credentials and security for one relay. |
| `TomSmtpSecurity` | Plain, STARTTLS or implicit TLS. |
| `TomSmtpConnection` | The injectable seam. This is what lets the suite assert STARTTLS, AUTH, a rejected recipient and a `4xx` deferral with no relay running. |
| `TomSocketSmtpConnection` | The production implementation of that seam, over a real socket. |
| `TomSmtpReply` | One reply: the code, and the lines that came with it. |

### SMS

Source: `sms_transport.dart`

There is no `TomSmsConnection` mirroring `TomSmtpConnection`, because SMS has no
protocol — every gateway is an HTTP API of its own invention. The vendor's
vocabulary goes behind a protocol object instead.

| Type | What it is |
| --- | --- |
| `TomSmsTransport` | Real SMS delivery over an HTTP gateway. One request per recipient, so partial delivery stays per-number. |
| `TomSmsGatewaySettings` | Endpoint, credentials and defaults for one gateway. |
| `TomSmsAuthScheme` | How that gateway is authenticated against. |
| `TomSmsGatewayProtocol` | The vendor mapping: request out, answer in. |
| `TomFieldMappedSmsProtocol` | The one shipped implementation — expresses the common gateways by naming their fields rather than by writing code per vendor. |
| `TomSmsSubmission` | One message to one number, already measured — what a protocol is handed to encode. |
| `TomSmsGatewayRequest` | The request a protocol builds. |
| `TomSmsGatewayAnswer` | The answer a protocol reads, before it becomes a receipt. |
| `TomSmsBodyFormat` | How the request body is encoded. |
| `TomSmsSegmentation` | GSM 03.38 length arithmetic. `text.length` is the wrong number in three separate ways, and an SMS is billed per *segment*. |
| `TomSmsEncoding` | GSM or UCS-2 — one character outside GSM 03.38 moves the whole message. |

### Push

Source: `push_transport.dart`

The SMS gateway's shape — the transport owns what every push service shares,
a protocol the vendor's vocabulary — with the two services that reach nearly
every device written down rather than described.

| Type | What it is |
| --- | --- |
| `TomPushTransport` | Real push delivery. One request per device token, so a dead token is a rejected recipient rather than a failed message; a rejected credential is refreshed and the token tried once more. |
| `TomPushProtocol` | The service mapping: request out, answer in, credential codes recognised. |
| `TomFcmPushProtocol` | Firebase Cloud Messaging's HTTP v1 API. |
| `TomApnsPushProtocol` | Apple's push service, over HTTP/2. |
| `TomFieldMappedPushProtocol` | Any other JSON push API, described by field paths. |
| `TomPushCredential` | The bearer token a service authenticates with, and how to forget it. |
| `TomFcmServiceAccountCredential` | An FCM access token minted from a service-account key and cached until shortly before it expires. |
| `TomApnsProviderToken` | An ES256 APNs provider token, reused for fifty minutes. |
| `TomStaticPushCredential` | A token the deployment already has. |
| `TomPushExchange` · `TomHttp1PushExchange` · `TomHttp2PushExchange` | The wire by HTTP version — the injectable seam, and the reason APNs works at all: it answers only HTTP/2. |
| `TomPushSubmission` · `TomPushGatewayRequest` · `TomPushGatewayResponse` · `TomPushGatewayAnswer` | The values a protocol maps between, so `encode` and `decode` stay pure. |

Both vendor protocols are tested against scripted answers in the vendors'
documented formats, not against the live services.

### Webhook

Source: `webhook_transport.dart`, `webhook_signing.dart`

| Type | What it is |
| --- | --- |
| `TomWebhookTransport` | POSTs `TomMessage.toJson()` to the URL in the message's recipient address, as `application/json` — or as a JWE to an endpoint with an encryption key — signed per endpoint, through the installed proxy and only to addresses the guard lets through. Classified by HTTP status alone — a webhook endpoint answers for itself, where an SMS gateway answers for a carrier. |
| `TomWebhookSettings` | The timeout, headers applied to every call (they win over the message's, because they carry the credential), how much of the answer the receipt keeps, and the address guard (on by default: a tenant's URL must not reach the deployment's own network). |
| `TomWebhookEndpointSecurity` | An endpoint's signer and encryption key, answered per delivery by the transport's `endpointSecurity`. |
| `TomWebhookSigner` | The HMAC-SHA256 signature over `<event id>.<timestamp>.<body>` (`x-tom-event-id`, `x-tom-timestamp`, `x-tom-signature`); `verify` accepts the current and the previous secret and refuses deliveries older than five minutes. |

A message addressing two URLs is refused **permanently**: the outbox retries a
message rather than a recipient, so a POST that succeeded at one endpoint and
failed at another would be re-sent to both, and a webhook is not idempotent.
Fan-out is two messages. The message's `traceparent` and `tracestate` headers
are not posted: the call carries its own client span's position, so the
receiver continues the delivery rather than the request that queued it.

### Delivery reports

Source: `delivery_report.dart`, `delivery_report_sql.dart`,
`sql_delivery_report_store.dart`, `delivery_callback_verifier.dart`,
`delivery_report_endpoint.dart`, `suppression_list.dart`, `suppression_sql.dart`,
`sql_suppression_list.dart`

A transport's receipt records that the far side *accepted* the message. What the
carrier did with it afterwards arrives minutes or hours later, on a callback, and
`TomDeliveryReceipt.remoteId` is the only thread between the two.

| Type | What it is |
| --- | --- |
| `TomDeliveryReport` · `TomDeliveryState` | What a carrier says became of a message. A state is not an outcome: a message can be `TomDeliveryOutcome.delivered` and `TomDeliveryState.failed`. |
| `TomDeliveryCorrelation` | The `remoteId` → message row: which message an id stands for, the addresses it was sent to, and the last state and code reported. |
| `TomDeliveryReportStore` · `TomMemoryDeliveryReportStore` · `TomSqlDeliveryReportStore` · `TomDeliveryReportRow` | The index. Memory is right for a test; the SQL store is what a deployment needs, because a callback that arrives after a restart must still match. |
| `deliveryReportTable` · `deliveryReportTableDdl` · `defaultDeliveryReportTable` | The table, declared once — the DDL, the statements and the convergence guard all derive from it. |
| `TomDeliveryReportProtocol` · `TomFieldMappedDeliveryReportProtocol` · `TomDeliveryCallback` | The carrier's callback shape, described in configuration rather than coded — the same seam `TomSmsGatewayProtocol` is. `twilio()` and `vonage()` are the mapping filled in for those carriers' documented callbacks; `codeStates` reads an error code as the state it means, so a full queue is not mistaken for a dead number. |
| `TomDeliveryReportService` · `TomDeliveryReportServer` · `TomDeliveryReportEndpoint` | The inbound `POST`/`GET /messaging/delivery-report` route. Public, because a carrier has no account here, and gated by the verifier `TomDeliveryReportEndpoint.install(store:, protocol:, verifier:)` is given. Nothing is installed by default, and an uninstalled endpoint refuses everything. The body is read once; a form body's fields join the query parameters, and the request is verified before anything is decoded. |
| `TomDeliveryCallbackVerifier` · `TomDeliveryCallbackRequest` · `tomConstantTimeEquals` | What gates the route: a verifier judges the callback as received (method, URL, headers, body, parameters), every comparison in constant time. |
| `TomSharedSecretCallbackVerifier` | A shared secret in a header (`x-tom-delivery-secret` by default), for a carrier or gateway that can add one. Only as safe as the TLS under it. |
| `TomTwilioCallbackVerifier` | Twilio's `X-Twilio-Signature`: HMAC-SHA1 under the auth token over the URL and the sorted POST parameters (a JSON callback: the URL and its `bodySHA256`). `publicUrl` names the URL Twilio called when a proxy stands in front. Twilio signs no timestamp, so there is no replay window. |
| `TomVonageCallbackVerifier` · `TomVonageSignatureMethod` | Vonage's `sig` over every other parameter, by the method the account is set to (`md5hash`, or HMAC `md5` / `sha1` / `sha256` / `sha512`); a receipt whose `timestamp` is further than `maxAge` (five minutes) from now is refused. |
| `TomSuppressionList` · `TomSuppressedAddress` · `tomSuppressedDetail` | What a report changes: a `failed` report suppresses the address it names, or its message's single address, and the router sends nothing to it until released. Keyed by channel and normalised address (email without case, a phone number by its digits); the deployment's, not a tenant's. |
| `TomMemorySuppressionList` · `TomSqlSuppressionList` · `TomSuppressionRow` · `suppressionTable` · `suppressionTableDdl` · `defaultSuppressionTable` | The list in memory and in `tom_message_suppression`, declared once. |

### The idempotent receiver

Source: `inbox.dart`, `inbox_sql.dart`

| Type | What it is |
| --- | --- |
| `TomInbox` | The contract: `process(consumer, messageId, work, {acknowledge})` records the message and runs `work` in one transaction, then acknowledges — a duplicate too, so the broker stops redelivering it. A failing `work` rolls back, is not acknowledged and is rethrown. `recordAndRun` is the atomic step an implementation supplies; `hasProcessed` and `purgeProcessedBefore` read and prune the records. |
| `TomInboxOutcome` | `processed` or `duplicate`. |
| `TomSqlInbox` · `TomInboxRow` | The inbox in a table of the data source the consumer's work writes to, so the record and the work commit together — a tenant table, placed for the tenant in context on every call; two simultaneous deliveries are serialised by the table's key. |
| `TomMemoryInbox` | The same contract in a map of the process — for tests; it forgets everything on restart. |
| `inboxTable` · `inboxTableDdl` · `defaultInboxTable` | `tom_message_inbox`, declared once and listed by `frameworkOwnedTables`. |
| `TomInboxException` | An empty or over-long consumer name or message id (`messaging.inbox.invalid_consumer`, `messaging.inbox.invalid_message_id`). |

### The bus relay

Source: `bus_relay.dart`

| Type | What it is |
| --- | --- |
| `TomBusRelay` | Messages for a `TomMessageBus` queued on a `TomJobStore` and published by a scheduler of its own. `publish(topic, payload, {key, headers, id, codec})` answers the message id; inside a transaction on a `TomSqlJobStore` the run is written in it, so the message is published after the commit or never. A message id the relay holds is not queued again; a publish the bus refused is retried (`retryPolicy`, 10 attempts from 5 s to 5 min); the message is published in the trace it was queued in. `tick()` publishes what is due, `start()` publishes on the tick interval, `close()` stops it and leaves the bus open. A memory store, the default, joins no transaction. Throws `messaging.bus_relay.closed` once closed. |
| `tomBusRelayJobName` | The scheduler job name the relay registers under (`messaging.bus_relay`). |

### The vendor mapping's path

Source: `vendor_mapping.dart`

| Type | What it is |
| --- | --- |
| `tomVendorValueAt` | The dotted-path reader `TomFieldMappedSmsProtocol` and `TomFieldMappedDeliveryReportProtocol` share. A numeric segment indexes a **list**, because almost every gateway wraps its answer in one — Vonage, MessageBird, Infobip, Plivo and ClickSend all answer per recipient. Twilio is the outlier, and a map-only reader would express Twilio and none of the others. |

Worked mappings for three named vendors live in
`example/messaging/sms_gateway_presets.dart`, as an **example** rather than as
library API: a preset in the framework is a vendor's API frozen into a release,
and a stale example is obviously the reader's to update while stale library API
is not.

### The MIME document

Source: `mime_encoder.dart`

| Type | What it is |
| --- | --- |
| `TomMimeEncoder` | Renders a `TomMessage` as the RFC 5322 / MIME document a relay receives. Writes no `Bcc:` header at all — naming blind copies in the document is what makes a blind copy not blind. |

### The durable queue

Source: `outbox.dart`

| Type | What it is |
| --- | --- |
| `TomMessageOutbox` | The send queue, on the kernel's job scheduler. A send that outlives the process that asked for it, with retry driven by the permanent/transient distinction above. Each message's run is enqueued with `windowed: false` under its own id and takes no window, so two messages queued in the same microsecond, on two nodes, stay two runs. The message id is the idempotence key: `send` answers `false` and queues nothing for an id the store still holds — queued, delivered or failed for good — until `purgeFinished` removes its run. `send(message, notBefore: instant)` holds a message until that instant. Inside a transaction, on a `TomSqlJobStore`, `send` and `sendNow` queue the message in it: it commits or rolls back with the business write that caused it (see `doc/messaging.md`, Queueing Inside a Transaction); a `TomMemoryJobStore`, the default, queues at once. `start()` registers it in `TomMessageOutbox.started`, which the framework readiness check on `GET /ready` asks whether it is delivering. With a tracer installed, `send` is a producer span, `outbox send`, written into the message's headers as `traceparent` / `tracestate`, and the delivery a consumer span, `outbox deliver`, continuing it. |
| `tomOutboxJobName` | The scheduler job name the outbox registers under (`messaging.outbox`). |

### Application messaging

Source: `templated_message_service.dart`, `email_service.dart`, `sms_service.dart`, `push_service.dart`

| Type | What it is |
| --- | --- |
| `TomTemplatedMessageService` | The shared base owning `send`, `sendNow` and `requiredText`. A subclass supplies only `channelName` and `render`, so the convention cannot drift per channel. |
| `TomEmailRequest` | An email named by a template key. Has **no** subject field: a request type that cannot express a literal is a resource rule the compiler enforces. |
| `TomEmailService` | Resolves `<templateKey>.subject` / `.text` / `.html` in the recipient's locale and queues the result. |
| `TomSmsRequest` | The same for SMS, with no text field. |
| `TomSmsService` | One sub-key — `<templateKey>.text` is the whole template — plus the segment budget, checked before anything is queued. |
| `TomPushRequest` | The same for push, with no title or body field, and a data map for the app. |
| `TomPushService` | Two sub-keys — `<templateKey>.title` and `.body`, both required. |

## Quick start

```dart
import 'package:tom_core_server/tom_core_server.dart';

Future<void> main() async {
  final message = TomMessage.email(
    from: TomRecipient('build@example.com', displayName: 'Build Robot'),
    to: [TomRecipient('ada@example.com')],
    subject: 'Nightly build failed',
    text: 'The 03:00 build failed on step 4.',
  );

  // No relay, no socket: the stand-in transport records what it was asked to
  // send, which is what makes every rule above assertable in a unit test.
  final transport = TomMemoryMessageTransport();
  final receipt = await transport.send(message);

  print(message.channel.name);   // email
  print(receipt.outcome.name);   // delivered
}
```

See [`doc/messaging.md`](../../../../doc/messaging.md) for the full treatment:
why this is not a mailer call, the open-channel decision, the one distinction a
transport must get right, the SMTP conversation, the SMS gateway shape and its
segment arithmetic, the push protocols and credentials, what "queued" guarantees, the application template rule, the idempotent receiver, and the bus relay.
The connection-free surface runs in
`example/messaging/messaging_example.dart` and, for the template layer, in
`example/messaging/messaging_templated_example.dart` — `test/messaging_test.dart`
executes both and requires them to exit 0, and that same suite drives the SMTP
and SMS protocols through their injectable seams.
`test/email_service_test.dart`, `test/sms_service_test.dart` and
`test/push_service_test.dart` cover the three application services,
`test/sms_transport_test.dart` the gateway mapping and its segment arithmetic,
`test/push_transport_test.dart` the push protocols, credentials and exchanges,
`test/inbox_test.dart` and `test/inbox_db_test.dart` the inbox in memory and
against a database (`example/messaging/inbox_example.dart` runs it end to end),
`test/bus_relay_test.dart` the bus relay and `test/outbox_transaction_db_test.dart`
the outbox and the relay inside database transactions,
and `test/readme_quick_start_test.dart` runs the snippet above.

---

Part of [`tom_core_server`](../../../../README.md) — see the package README for
installation, the full module map, and ecosystem context.
