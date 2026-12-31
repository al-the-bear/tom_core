# http_connection

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and internal (`publish_to: none`).

Platform-neutral HTTP client primitives used by the remote-call layer: typed
methods, headers, MIME types, endpoint/API descriptors, the server-call
machinery that the server and Flutter layers build their transports on, the
streaming file-transfer client that moves large payloads without buffering them,
the resilience policies — timeout, total deadline, retries, circuit breaker,
bulkhead — every outgoing call runs under, and, on `dart:io`
(`tom_core_kernel_io.dart`), the forward proxy and address guard a server's
outgoing calls connect through.

## Key types

| Type | Responsibility |
| --- | --- |
| `TomHttpMethod` | Typed HTTP verbs — `TomHttpMethod.get`, `.post`, `.put`, `.delete`, … |
| `TomHeader` | A typed HTTP header. |
| `TomMimeType` / `StaticFileMimetypeMapping` | MIME type values and extension→type mapping. |
| `TomRemoteApis` / `TomApi` / `TomApiEndpoint` | Declarative API + endpoint descriptors. `TomApi.version` puts an API under a `/v<version>` path segment (`TomApi.path`, `TomApiEndpoint.path`); `TomApiEndpoint.resolveUri` builds a call's address from the declaration, so a client names no URI of its own. `TomApiEndpoint.bindings` holds the operation's `TomApiBinding`s — the same operation served again under another method and path in a resource protocol's shape (`201`/`Location`, `204`, `ETag`/`If-Match`, `406`, problem+json), which tom_core_server mounts. |
| `TomServerCall` / `TomServerCallSpecs` / `TomServerCallLoad` / `TomServerCallError` | A remote call, its spec, payload, and error. `TomServerCallSpecs.timeout` (also declarable per `TomApiEndpoint`) bounds the exchange; without one a call waits indefinitely. |
| `TomRequestAbortedException` / `TomRequestTimeoutException` | Why a call ended early — cancelled by this application, or unanswered past its deadline. Kept as siblings rather than as a subtype, because only the second is worth retrying. |
| `TomServerChannel` / `TomServerEndpoint` | Channel and endpoint abstractions. `TomServerEndpoint.createApiServerEndpoint` turns a declaration into a callable endpoint, resolving its address through `resolveUri` — so the declarative half of the contract is reachable through the factory, not only by hand. |
| `TomHttpClientAbstractFactory` / `TomDefaultHttpClientFactory` / `TomHttpClientFactory` | Pluggable HTTP-client construction: the contract a custom factory implements, the shipped implementation (a `TomResilientClient` over the installed outbound client, else the platform's), and the resolver that answers from a per-instance override or the process-wide registration. |
| `TomAuthRefresher` / `TomAuthRetryPolicy` / `TomAuthExpiredException` | Refresh-and-retry on an expired token. A client implements `TomAuthRefresher` over whatever auth mechanism it has; `tomDefaultAuthRetryPolicy` treats a single `401` as an expiry and retries exactly once, and is replaceable by registering another `TomAuthRetryPolicy` as a bean. |
| `TomContentDisposition` | The `Content-Disposition` header values — how a client should treat the body, inline or as an attachment. |
| `TomServerConnectionException` / `TomEndpointException` / `TomClientRemoteContextException` | Raised by the connection, the endpoint declaration, and the remote-context configuration respectively. |
| `TomFileTransferException` / `TomMimeTypeException` | Raised by the file-transfer stack and by MIME-type parsing. |
| `TomClientRemoteContext` | Which remote a client addresses. Installed once at startup by `setCurrent`; `runWithContext` shadows it on the `Zone` to reach a second server from part of a program. |
| `TomFileTransferClient` / `TomHttpFileTransferClient` / `TomMemoryFileTransferClient` | Streaming file transfer — upload, download, describe, remove — addressed by application-owned *slot* rather than by storage key. Neither direction buffers a whole file; the in-memory client honours the same contract for tests and offline modes. |
| `TomFileSource` / `TomFileMetadata` / `TomTransferProgress` / `TomTransferCancellation` | The transfer value types: the bytes to send (re-openable, so a retry sees them again), what the server stored, how far a transfer has got, and the shared cancel signal. |
| `TomResilientClient` | A `package:http` client applying the resilience policies of each call's destination (`scheme://host:port`): a timeout per attempt (30 s by default), a total deadline across the attempts (the destination's `deadline`, or the caller's `TomHttpDeadline`), retries with jittered backoff for idempotent or `Idempotency-Key` calls, a circuit breaker (consecutive failures, or failures within a window) and a bulkhead; each attempt's latency goes to `tom_http_client_attempt_duration_seconds`. Made without an inner client, it takes one from `TomOutboundHttp` at its first request. Every call carries a child span of the current trace (`propagateTrace`); with a tracer installed (`TomTracing`) the call is a `client` span named after its method, whose position the callee continues. |
| `TomOutboundHttp` | Where a `TomResilientClient` without its own inner client gets one: `package:http`'s default, or the factory a server installed (its proxy and address guard). |
| `TomHttpDeadline` | `within(budget, body)`: a total deadline for every outgoing call made inside `body` — attempts, backoffs and bulkhead waits together; nested deadlines keep the earlier. |
| `TomOutboundConnections` / `TomOutboundProxy` / `TomAddressGuard` / `TomAddressRange` (`tom_core_kernel_io.dart`) | The forward proxy (absolute-form requests, `CONNECT` for `https`, a no-proxy list of names, domains and CIDR ranges, Basic credentials) and the address guard (loopback, private, link-local, unique-local, unspecified, multicast and cloud-metadata addresses refused unless allowed, every resolved address checked and the checked one connected to, so every redirect is checked too); `configure` reads the `proxy` and `addressGuard` keys of `httpClient` and installs them behind `TomOutboundHttp`. |
| `TomHttpResilience` | The isolate's defaults, per-destination policies and per-destination breaker and bulkhead state; `configure` applies a configuration map, `reset` forgets everything for tests. |
| `TomHttpResiliencePolicy` / `TomHttpRetryPolicy` / `TomCircuitBreakerPolicy` / `TomBulkheadPolicy` | The policy of one destination and its parts; a `null` part is switched off. |
| `TomCircuitBreaker` / `TomCircuitState` / `TomBulkhead` | One destination's breaker, where its circuit stands, and its bulkhead. |
| `TomHttpResilienceException` | A call refused or abandoned by a policy: `http.client.timeout`, `http.client.deadline_exceeded`, `http.client.circuit_open`, `http.client.bulkhead_full`, `http.client.address_refused`, `http.client.config.invalid`. |

## Quick start

```dart complete
import 'package:tom_core_kernel/tom_core_kernel.dart';

void main() {
  // Typed HTTP verbs instead of raw strings.
  const method = TomHttpMethod.post;
  print(method.name); // POST
}
```

---

Part of [`tom_core_kernel`](../../../../README.md) — see the package README for
installation, the full module map, and ecosystem context.
