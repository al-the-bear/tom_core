# server

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and internal (`publish_to: none`).

The HTTP server entry point. `TomServer` is constructed from a
`TomBaseServerConfiguration`, builds its endpoint router during `start`, and
binds the listener. Each request gets a `TomRequestLogInfo` record, a W3C
trace context and a kernel `TomRequestId` — set by
`tomRequestContextMiddleware` before anything else runs, so every log line,
exception and audit entry of the request correlates, and echoed as the
`X-Request-Id` and `traceparent` response headers — and its own current
transaction, because the authentication middleware runs the request inside a
[`TomTransactionManager`](../transactions/readme.md) scope; without it, requests
interleaving in one isolate would share whichever transaction the manager last
made current.

**Which request id.** `TomRequestIdPolicy` chooses it: the configured
request-id header (`X-Request-Id` by default) **only from a trusted proxy** and
only when the kernel's `TomRequestId.isValid` accepts its value; otherwise the
request's trace id — the caller's, when its `traceparent` is valid, so caller
and server log one id for one piece of work, or the id of the trace the request
starts. A malformed header of either kind is ignored, never refused. The
`requestIds` configuration key (`header`, `trustedProxies`) sets the policy;
`start` applies it (`TomServer.configureRequestIds`), and a value of the wrong
shape stops the start with `server.request_ids.config.invalid`
(`TomRequestIdException`).

## Key types

| Type | Responsibility |
| --- | --- |
| `TomServer` | The server: `TomServer(configuration)`; builds the `TomEndpointRouting` and starts listening. |
| `TomRequestLogInfo` | Captured per-request log metadata, including the matched endpoint's `route` pattern the request metrics are labelled with. |
| `tomRequestLogInfoMiddleware` | Seeds a new `TomRequestLogInfo` into every request's context; `start` installs it directly inside the shutdown gate. |
| `tomRequestContextMiddleware` · `tomRequestIdHeader` | Continues or starts the trace (keeping a valid `tracestate`), takes the request id the policy chooses, runs the rest of the pipeline in a zone carrying both, and answers with the policy's request-id header and `traceparent`. |
| `TomRequestIdPolicy` · `TomRequestIdException` | Which request id a request runs under: the request-id `header` believed from the `trustedProxies`, else the trace id (`resolve`). `TomRequestIdPolicy.current` is the policy the pipeline applies, set by `configure` from the `requestIds` key; a malformed value throws `server.request_ids.config.invalid`. |
| `TomGracefulShutdown` · `tomProbePaths` | What the server does between SIGTERM and exiting: readiness off, the listener closed, new requests refused with `503` while the probe paths pass, the requests and scheduled runs in flight finished within the grace period, leases released and pools closed. `TomServer.gracefulShutdown` holds the server's; `TomServer.shutdown()` runs it without a signal. |
| `TomServerClock` | The framework's clock in a server: `install` puts a `TomControllableClock` over the clock file `testClockFile` — or the object `testClockObject` names in object storage — in `TomClock.current`, honoured only with `testSupport`; `reportIgnoredSetting` raises the operations alert and the audit entry for a clock setting found without it. `start()` installs it unless the application installed a clock. |
| `TomObjectClockSettingStore` | The clock setting in one object of object storage: read from a copy refreshed in the background, written only asynchronously by conditional puts (`clock.error.asynchronous_store` for the synchronous changes). |
| `TomSecurityHeaders` · `TomContentSecurityPolicyHook` · `tomSecurityHeadersMiddleware` · `TomSecurityHeadersException` | The security headers every response carries unless it sets its own: HSTS on an HTTPS request, a deny-all `Content-Security-Policy`, `nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`. The middleware applies `TomSecurityHeaders.current`, set by `configure` from the `securityHeaders` key; a hook may choose the CSP per request; a malformed value throws `server.security_headers.config.invalid`. |
| `TomMutualTls` · `TomTlsConnectionInfo` · `TomMutualTlsClientFactory` · `TomMutualTlsException` | Mutual TLS between services: a client certificate verified against the client CA and listed by its SHA-256 fingerprint names a service principal; `requiredPaths` only such a caller may reach (`401`, `server.mutual_tls.required`, without one). `serve` binds the socket so each request carries its certificate; the client factory presents this service's own certificate on outgoing calls. Set by `configure` from the `mutualTls` key; a malformed value throws `server.mutual_tls.config.invalid`. |
| `TomDevelopmentTls` · `TomDevelopmentTlsException` | No TLS material is committed. A development server that leaves `certificateChain` / `privateKey` unset binds with the self-signed `localhost` pair generated for this machine (`~/.tom/dev_keys/tls.json`, owner-only, beside tom_crypto's development keys) and warns; outside a development or test runtime `start()` refuses to serve TLS without its own pair, before anything else (`checkDevelopmentTlsMaterial`, `server.tls.development_pair`). In `development_tls.dart` and `server.dart`. |
| `TomEndpointCredentials` | The path prefixes whose `Authorization` header belongs to the endpoint rather than the framework — the SCIM endpoints, whose identity provider presents a static secret. `extractAuthentication` leaves such a header unread and reports `TomCredentialOutcome.endpointCredential`; the endpoint checks it. |

## Quick start

```dart
import 'package:tom_core_server/tom_core_server.dart';

void main() {
  // `configuration` is your TomBaseServerConfiguration subclass (it supplies
  // the bind address/port, TLS, datasources, and endpoint registrations).
  final server = TomServer(configuration);
  server.start();

  // The server is now listening; each request runs under a TomRequestId.
}
```

> **A long-running service, and a fragment.** `configuration` stands for your
> own `TomBaseServerConfiguration` subclass, so this does not compile as
> written; and once it does, it is meant *not* to return — the bound listener
> holds the isolate open for as long as the deployment serves. That is the one
> module here where a program that never terminates is the correct one, which
> is why the other quick starts stop their timers and close their sockets and
> this one does not.

`start()` does one thing before it binds anything: when the configuration
carries a service credential, the deployment logs *itself* in
([`TomServerSelfLogin`](../authentication/readme.md)) and installs the
`TomServerPrincipal` that caps every user's grants at `min(user, server)`.
Binding first would serve requests uncapped for as long as the login took, so a
configured deployment that cannot log in has the error rethrown and **never
binds the socket** — `start()`'s future rejects with the error. A deployment that configures no credential skips
the login and is unaffected.

**Logs and readiness.** `start` applies `logFormat` — `json` writes one JSON
object per line carrying `trace_id`, `span_id`, `request_id` and `tenant`
(`TomServer.applyLogFormat`) — and, with `frameworkReadiness` on (the default),
answers `GET /ready` from the framework's own checks unless the application
installed a readiness analyzer — see
[`doc/healthcheck.md`](../../../../doc/healthcheck.md).

**Outgoing HTTP calls.** `start` applies the `httpClient` key of the
configuration resources (`TomServer.configureHttpClients`,
`TomServer.httpClientConfigurationKey`) to the kernel's `TomHttpResilience`:
the timeout, retry, circuit-breaker and bulkhead policies every framework call
to another service runs under, overall and per destination. A value of the
wrong shape stops the start with `http.client.config.invalid` — see
[`doc/configuration.md`](../../../../doc/configuration.md#outgoing-http-calls).

**Browser and transport security.** Right after, `start` applies the
`securityHeaders`, `cors`, `sessionCookie` and `mutualTls` keys
(`TomServer.configureSecurity`), each when present: the security headers every
response carries, the CORS allow-list of browser origins (empty by default, so
no cross-origin page may read a response until its origin is listed), a browser
session's `HttpOnly` cookie with its CSRF check, and the client CA and service
certificates of mutual TLS, with which `start` binds through
`TomMutualTls.serve` — see
[`doc/server.md`](../../../../doc/server.md#browser-and-transport-security).

**Feature flags.** Next `start` applies the `featureFlags` key
(`TomServer.configureFeatureFlags`, `TomFeatureFlagsServer.configurationKey`):
the deployment's flags, installed as the `TomRuleFlagProvider` that
`TomFeatureFlags` reads for each request. Without the key the installed
provider stands — see
[`doc/configuration.md`](../../../../doc/configuration.md#feature-flags).

**Request ids.** Then `start` applies the `requestIds` key
(`TomServer.configureRequestIds`, `TomRequestIdPolicy.configurationKey`): the
request-id header and the proxies it is believed from. Without the key
`X-Request-Id` is echoed and believed from no one, so every request runs under
its trace id — see [`doc/server.md`](../../../../doc/server.md#request-ids).

**Idempotency keys.** `start` applies the `idempotency` key of the
configuration resources (`TomServer.configureIdempotency`,
`TomServer.idempotencyConfigurationKey`) right after: a `datasource` keeps the
records of `@TomIdempotent` endpoints in a `TomSqlIdempotencyStore` shared by
every instance, and `retentionMinutes` / `inProgressTimeoutSeconds` set how
long a response is replayed and when an abandoned claim is taken over. Without
the key the records stay in memory, on one process — see
[`doc/configuration.md`](../../../../doc/configuration.md#idempotency-keys).

**Field-level encryption.** `start` then awaits the `fieldEncryption` key
(`TomServer.configureFieldEncryption`, `TomFieldEncryption.configurationKey`):
the data-key table and the key-encryption keys `@TomEncrypted` columns are
encrypted under, from which it installs the keyring before the deployment's own
login and before anything reads an entity. Without the key no keyring is
installed, and an encrypted column fails its first write with
`field_encryption.not_configured` — see
[`doc/configuration.md`](../../../../doc/configuration.md#field-level-encryption).

**Privacy.** Right after, `start` applies the `privacy` key
(`TomServer.configurePrivacy`, `TomPrivacy.configurationKey`): the table of the
subject keys the audit trail seals personal values under, wrapped under the
keyring's key-encryption keys. Without the key no subject keys are installed and
personal values are recorded as they are — see
[`doc/configuration.md`](../../../../doc/configuration.md#privacy).

**Migrations at start.** Then `start` awaits the `migrations` key
(`TomServer.migrateOnStart`, `TomDbMigrations.configurationKey`): with
`onStart: true` it runs `TomDbMigrations.migrateAll` — the system schema, then
every tenant by its type — before anything else reads a table. A failing system
schema stops the start; a failing tenant is marked `migration-failed` and the
start goes on. Then it refuses to start unless the system schema serves this
code (`TomServer.guardSchemaOnStart`): behind the code, or ahead by a migration
not marked `-- tom:expand` — see
[`doc/configuration.md`](../../../../doc/configuration.md#migrations-at-start).

**Transaction recovery.** Then `start` awaits the `transactions` key
(`TomServer.recoverTransactions`, `TomTransactionRecovery.configurationKey`):
the one-phase data source two-phase commit decisions are recorded in, and with
`recoverOnStart` a recovery of the branches a dead process left prepared —
committing those a recorded decision names, rolling back the rest — before the
server takes a request that could meet their locks. Without the key no decision
is recorded and nothing is recovered — see
[`doc/configuration.md`](../../../../doc/configuration.md#transaction-recovery).

**Graceful shutdown.** `start` puts the shutdown gate outermost in the
pipeline but for the address guard and registers `TomServer.gracefulShutdown` for SIGTERM and SIGINT: on
either signal `/ready` turns to `503`, the listener closes, a new request is
refused with `503` and `Connection: close`, the requests and scheduled runs in
flight get `shutdownGracePeriodSeconds` to finish, the outboxes and schedulers
release their leases, the data sources close their pools, and the process exits
(`exitOnShutdownSignal`) — see
[`doc/server.md`](../../../../doc/server.md#graceful-shutdown), with the
Kubernetes settings.

**Metrics.** `start` places the metrics module's scrape endpoint (when
`metricsEndpoint` is on) and request series at the outer edge of the pipeline,
and pushes over OTLP through `TomServer.metricsExporter` when `otlpEndpoint` is
set — see [`doc/metrics.md`](../../../../doc/metrics.md).

**Tracing.** With `tracing` on, `start` installs the tracing module's
`TomOtelTracer` (`TomServer.configureTracing`, kept as `TomServer.tracer`) right
after `configureHttpClients`, and `tomRequestContextMiddleware` opens each
request's server span, named `<METHOD> <route>` — see
[`doc/tracing.md`](../../../../doc/tracing.md).

See [`doc/server.md`](../../../../doc/server.md) for the boot sequence, the
middleware chain and the shutdown path, and
`example/server/server_example.dart` for a walkthrough of the surface a
deployment configures — it stops short of binding a socket, so unlike the
fragment above it is a program that runs and terminates;
`example/server/graceful_shutdown_example.dart` runs a graceful shutdown step
by step without a socket.
`test/server_test.dart` covers the module and
`test/server_self_login_test.dart` the credentialled boot described above,
replacing the one JSON POST rather than running an auth server;
`test/scim_test.dart` reads a claimed path as `endpointCredential`;
`test/structured_logs_readiness_test.dart` covers the correlation ids and the
log format, `test/request_ids_test.dart` the request-id rule and its
configuration; `test/graceful_shutdown_test.dart` the graceful shutdown, with a real
SIGTERM sent to a server process; `test/web_security_test.dart` the security
headers, mutual TLS over a real TLS socket, and `configureSecurity`;
`test/examples_test.dart` runs the example.

---

Part of [`tom_core_server`](../../../../README.md) — see the package README for
installation, the full module map, and ecosystem context.
