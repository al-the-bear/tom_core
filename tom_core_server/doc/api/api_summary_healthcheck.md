# Tom Core Server API Reference: Health Check Module

Health-check service for server monitoring: `GET /health` (liveness) and
`GET /ready` (readiness), each with a pluggable analyzer, so applications can
report custom status to container orchestration tools (Docker, Kubernetes),
and the framework's own readiness checks that answer `GET /ready` by default.

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomHealthStatus](#tomhealthstatus)
  - [TomHealthAnalyzer](#tomhealthanalyzer)
  - [TomHealthCheck](#tomhealthcheck)
  - [TomHealthCheckCancelled](#tomhealthcheckcancelled)
  - [TomDefaultHealthAnalyzer](#tomdefaulthealthanalyzer)
  - [TomHealthService](#tomhealthservice)
  - [TomHealthServer](#tomhealthserver)
  - [TomReadinessCheck](#tomreadinesscheck)
  - [TomFrameworkReadinessAnalyzer](#tomframeworkreadinessanalyzer)
- [Enums](#enums)
- [Global Functions and Constants](#global-functions-and-constants)

## Overview

Sources: `lib/src/tomserver/healthcheck/health_check.dart`,
`lib/src/tomserver/healthcheck/framework_readiness.dart`.

`TomHealthService` is a `@tomService` interface declaring two endpoints, both
public and unlogged: `GET /health` (**liveness** — am I running) and
`GET /ready` (**readiness** — can I serve traffic). `TomHealthServer` is its
`@tomComponent` implementation; it delegates each route to its own static
analyzer — `livenessAnalyzer` and `readinessAnalyzer` — and turns the
`TomHealthStatus` it gets back into the response. Applications provide custom
logic by extending `TomHealthAnalyzer` (overriding `analyzeHealth`) and
installing an instance on either before startup, through
`installLivenessAnalyzer` / `installReadinessAnalyzer`, which log the
replacement; both default to the shipped
`TomDefaultHealthAnalyzer`, which always reports healthy. Those are the
process-wide analyzers; an instance may carry its own —
`TomHealthServer(liveness: ..., readiness: ..., timeout: ...)` — for a process
serving two services whose health is not the same question, and takes what it
leaves out from the process-wide setting.

Each analysis receives a `TomHealthCheck`: the probe that asked, the deadline,
and whether the probe has given up. When the deadline passes the probe answers
`TIMEOUT` and the check is cancelled; an analyzer that looks — between its
steps with `throwIfCancelled`, or by racing a wait against `cancelled` — stops
its work. Cancellation is cooperative, because Dart cannot abort a future in
flight.

Two routes because the questions have **opposite consequences**: a failing
liveness probe restarts the process, a failing readiness probe takes it out of
the load balancer and leaves it running. So the split is by what the check
touches — a liveness analyzer looks at the process, a readiness analyzer at what
the process needs. A dependency being down is a reason to stop receiving traffic
and not a reason to be killed.

**The status code is the verdict and the body is the reason**: `200` for
`TomHealthVerdict.healthy`, `503` for `TomHealthVerdict.unhealthy`, with the
analyzer's message served verbatim either way. That is what makes an ordinary
probe correct — a load balancer's default check and a Kubernetes `httpGet` probe
read the code and nothing else — while a probe that wants the reason still reads
the body.

`TomFrameworkReadinessAnalyzer` is the readiness analyzer every Tom server
needs: every registered data source operational and answering `SELECT 1`, no
system schema of the last `TomDbMigrations.migrateAll` call running or failed — each shared schema and tenant listed with its state — every
started `TomMessageOutbox` delivering. `TomServer.start` installs it on
`GET /ready` when the `frameworkReadiness` configuration key is on (the default)
and the readiness analyzer is still the default one. Its body is `ready` or
`not ready` followed by one line per check (`TomReadinessCheck`). Liveness is
never answered by it.

A graceful shutdown (`TomServer.shutdown`, run on SIGTERM and SIGINT) begins with
`TomHealthServer.markShuttingDown`, after which `GET /ready` answers
`503 shutting down` without asking the readiness analyzer, and `GET /health`
still asks the liveness analyzer.

## Class Hierarchy

```text
TomHealthStatus          (a verdict and a message)
TomHealthVerdict  (enum) (healthy 200 / unhealthy 503)

TomHealthAnalyzer  (abstract)
    ├── TomDefaultHealthAnalyzer
    └── TomFrameworkReadinessAnalyzer

TomHealthCheck           (one analysis in progress, cancellable)
TomServerException
└── TomHealthCheckCancelled

TomReadinessCheck        (one check of the framework analyzer)

TomHealthService  (abstract, @tomService)
    └── TomHealthServer  (@tomComponent, implements)
```

## Classes

### TomHealthStatus

What an analyzer concluded: a verdict a probe can act on, and a message a human
can read. The two are separate because they are different facts — encoding both
into one string is what forces every consumer to parse, makes a typo in an
analyzer a wrong verdict, and leaves an orchestrator no way to act without a
body matcher.

- **Extends:** none

#### Constructors

```dart
const TomHealthStatus.healthy([String message = 'OK'])
const TomHealthStatus.unhealthy(String message)
```

The message is optional on `healthy` and required on `unhealthy`: `OK` is what a
human reading a probe log expects and what keeps a `curl` from looking broken,
while an unhealthy answer that does not say why is the one somebody is reading at
three in the morning.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `verdict` | `TomHealthVerdict` | The verdict, which decides the HTTP status (final). |
| `message` | `String` | A free-form description, served as the response body verbatim (final). |
| `isHealthy` | `bool` | *(getter)* Whether `verdict` is `TomHealthVerdict.healthy`. |
| `statusCode` | `int` | *(getter)* The HTTP status this is answered with — `verdict.statusCode`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* Renders `TomHealthStatus(<verdict>: <message>)`. |

### TomHealthAnalyzer

Analyzer for customizing health check responses. Extend and override
`analyzeHealth` to implement checks such as database connectivity, external
service availability, or resource usage.

- **Extends:** none (abstract base)

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `analyzeHealth` | `Future<TomHealthStatus> analyzeHealth(TomHealthCheck check)` | Analyzes server health, returning the verdict a probe acts on and the message a person reads. `check` names the probe and its deadline, and is cancelled once the deadline passes: an analyzer stops cooperatively — between its steps with `check.throwIfCancelled()`, or by racing a long wait against `check.cancelled`. One that does not look keeps running to its end, because Dart cannot abort a future in flight. An analyzer that touches anything remote should still impose its own, shorter timeout: the framework's deadline can only say *that* the check did not answer, the analyzer's own can say **which** dependency was slow. |

### TomHealthCheck

One health analysis in progress, as its analyzer sees it: which probe asked,
under which deadline, and whether the probe has given up. Cancelled when the
deadline passes, so an analyzer can stop work nobody waits for any more — the
query it was about to send, the next dependency it was about to ask.

- **Extends:** none

#### Constructors

```dart
TomHealthCheck(String probe, Duration deadline)
```

`TomHealthServer.verdictOf` creates the check for every analysis it starts; an
application constructs one only to call an analyzer directly — composing the
framework's into its own passes its own check through instead.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `probe` | `String` | `liveness` or `readiness` (final). |
| `deadline` | `Duration` | How long the probe waits (final). |
| `isCancelled` | `bool` | *(getter)* Whether the probe has given up on this analysis. |
| `cancelled` | `Future<void>` | *(getter)* Completes when the probe gives up — to race a long wait against, e.g. `Future.any([query, check.cancelled])`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `throwIfCancelled` | `void throwIfCancelled()` | Throws `TomHealthCheckCancelled` once the probe has given up; does nothing before. Called between an analyzer's steps. |
| `cancel` | `void cancel()` | Marks the analysis cancelled; a second call does nothing. `verdictOf` calls it when the deadline passes. |

### TomHealthCheckCancelled

Thrown by `TomHealthCheck.throwIfCancelled`: the probe stopped waiting. Nobody
reads the analysis it ends — the probe has already answered `TIMEOUT` — so an
analyzer lets it propagate rather than catching it.

- **Extends:** `TomServerException`, key `healthcheck.check.cancelled`

#### Constructors

```dart
TomHealthCheckCancelled(String probe, Duration deadline)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `probe` | `String` | `liveness` or `readiness` (final). |
| `deadline` | `Duration` | The deadline that passed (final). |

### TomDefaultHealthAnalyzer

Default health analyzer that always reports healthy.

- **Extends:** `TomHealthAnalyzer`

#### Constructors

```dart
TomDefaultHealthAnalyzer()
```

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `analyzeHealth` | `Future<TomHealthStatus> analyzeHealth(TomHealthCheck check)` | *(override)* Always returns `TomHealthStatus.healthy()`. |

### TomHealthService

Health check service interface for server health monitoring. Declares the
`GET /health` endpoint that container orchestration tools call to verify
availability. Each response body is the installed `TomHealthAnalyzer`'s message
verbatim — so `"OK"` is the `TomDefaultHealthAnalyzer`'s answer rather than a
constant of the endpoint — and the status code is the verdict. Annotated
`@tomReflector` / `@tomService`.

- **Extends:** none (abstract)

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `health` | `Future<Response> health()` | Never completes with an error: whatever the analyzer does becomes a verdict. The `GET /health` endpoint — **liveness**: a plain-text status string with the status code carrying the verdict. Marked `@TomPublicAccess` and `logRequests: false`. Returns a shelf `Response` rather than a `String` because the status is part of the answer and a `String` has nowhere to put it — the pipeline's documented escape hatch, used here rather than inventing a directive in `endpoint_results.dart` because one caller is not a pattern. |
| `ready` | `Future<Response> ready()` | The `GET /ready` endpoint — **readiness**: the same shape, answered by `TomHealthServer.readinessAnalyzer`. `/ready` rather than `/health/ready`, because a sub-path reads as a refinement of the liveness answer while these are two questions; it is also the path the platforms' own examples use. |

### TomHealthServer

Default implementation of `TomHealthService`. Delegates each route to its own
analyzer; set either to a custom `TomHealthAnalyzer` before server startup for
advanced logic. Annotated `@tomReflector` / `@tomComponent`.

The static analyzers and deadline are the process-wide settings. An instance
may carry its own analyzers and deadline; each one it leaves out is the
process-wide one, read when a probe arrives, so a later installation still
reaches it. The bean the endpoints pipeline mounts is built with no arguments
and answers with the process-wide settings.

- **Implements:** `TomHealthService`

#### Constructors

```dart
TomHealthServer({
  TomHealthAnalyzer? liveness,
  TomHealthAnalyzer? readiness,
  Duration? timeout,
})
```

Throws `ArgumentError` on a zero or negative `timeout`, as
`installHealthTimeout` does.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `defaultHealthTimeout` | `static const Duration` | The deadline a process starts with: five seconds. Long enough that a real dependency check answers well inside it, short enough to beat the OS connect timeout it exists for. It only fires if the probe's own timeout is longer — Kubernetes defaults `timeoutSeconds` to 1. |
| `livenessAnalyzer` | `static TomHealthAnalyzer get` | The analyzer every `GET /health` request is answered by (defaults to `TomDefaultHealthAnalyzer`). Read-only: install with `installLivenessAnalyzer`. Named for the question rather than for the module, now that there are two: a `healthAnalyzer` beside a `readinessAnalyzer` would read as though it covered both. |
| `healthTimeout` | `static Duration get` | How long a probe waits for its analyzer before answering unhealthy. Read-only: install with `installHealthTimeout`. |
| `readinessAnalyzer` | `static TomHealthAnalyzer get` | The analyzer every `GET /ready` request is answered by — a separate instance, so installing one does not silently change the other. Defaults to always-ready: "not ready until told" would leave a deployment that never configures readiness with an empty load balancer, a healthy process and a passing liveness probe — a failure with no visible cause. |
| `liveness` | `TomHealthAnalyzer get` | The analyzer this instance answers `/health` with: its own, else `livenessAnalyzer`. |
| `readiness` | `TomHealthAnalyzer get` | The analyzer this instance answers `/ready` with: its own, else `readinessAnalyzer`. |
| `timeout` | `Duration get` | The deadline this instance's checks run under: its own, else `healthTimeout`. |
| `isShuttingDown` | `static bool get` | Whether `markShuttingDown` has been called: `GET /ready` then answers `503 shutting down`. Cleared by `resetHealthChecks`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `installLivenessAnalyzer` | `static void installLivenessAnalyzer(TomHealthAnalyzer analyzer)` | Installs the process-wide liveness analyzer, logging the replacement at info with both runtime types. A function rather than a setter because the analyzer is a global anything in the process can replace at any moment, including mid-serving, and an assignment leaves no trace for a deployment to read. Not sealed after startup: the analyzer must be replaceable before the bean context exists, and the framework cannot know when a deployment has finished installing. |
| `installReadinessAnalyzer` | `static void installReadinessAnalyzer(TomHealthAnalyzer analyzer)` | The same for the readiness analyzer. |
| `installHealthTimeout` | `static void installHealthTimeout(Duration timeout)` | Installs the process-wide deadline both probes answer under, logging the replacement. Throws `ArgumentError` on a zero or negative duration, which would make every probe answer `TIMEOUT` before its analyzer ran — wrong in the direction that looks safe, since `503` on liveness is a restart. |
| `resetHealthChecks` | `static void resetHealthChecks()` | Puts the module's process-wide state back the way a fresh process starts it: a fresh `TomDefaultHealthAnalyzer` on each probe, one instance each, the deadline at `defaultHealthTimeout`, and the shutting-down mark cleared. The supported way back for a test or an example; it logs like any other installation, because it is one. |
| `health` | `Future<Response> health()` | *(override)* Runs `liveness` through `verdictOf` under `timeout` and hands the result to `responseFor`. |
| `ready` | `Future<Response> ready()` | *(override)* Runs `readiness` through `verdictOf` under `timeout` and hands the result to `responseFor` — or, once `markShuttingDown` has been called, answers `503 shutting down` without asking the analyzer. |
| `markShuttingDown` | `static void markShuttingDown()` | Answers every later `GET /ready` with `503 shutting down`, without asking the readiness analyzer, and leaves liveness alone. The first step of a graceful shutdown (`TomServer.shutdown`): the load balancer stops sending new traffic while the requests already accepted finish, and liveness keeps answering because a draining process is alive. Logs once at info; a second call does nothing. |
| `verdictOf` | `static Future<TomHealthStatus> verdictOf(TomHealthAnalyzer analyzer, String probe, {Duration? timeout})` | Runs `analyzer` under `timeout` (default `healthTimeout`) and turns every way it can fail to produce a verdict into one: a timeout becomes `TIMEOUT: the <probe> check did not answer within …`, a thrown exception — synchronous or asynchronous — becomes `FAILED: the <probe> check threw …`. The throw is the likelier failure and the one that changes the response *shape*: an exception leaving the handler is answered by the endpoints pipeline's error envelope, a `500` carrying JSON rather than the plain text a probe was configured to read, and on liveness a `500` is a restart. Public so a deployment adding a probe route of its own gets the deadline and the failure handling rather than a second, thinner spelling. A timed-out analysis is cancelled: its `TomHealthCheck` is marked, and an analyzer that looks stops. Cancellation is cooperative — `Future.timeout` stops only the waiting — so an analysis is never started twice: a probe arriving while the analyzer's previous analysis is still pending waits on that one under its own deadline, the first deadline to pass cancels it, and an analyzer that ignores the cancellation and hangs costs one pending future rather than one per probe. |
| `responseFor` | `static Response responseFor(TomHealthStatus status)` | The HTTP response one status is served as: `status.statusCode`, the message as the body, and `text/plain` — set here because a handler returning a `Response` bypasses the endpoint's `produces`. Public and static so a deployment writing its own health route answers with the same shape rather than a second spelling of it. |

### TomReadinessCheck

One check of `TomFrameworkReadinessAnalyzer`: what was checked, and what was
found.

- **Extends:** none

#### Constructors

```dart
const TomReadinessCheck(String subject, {required bool passed, String? detail})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `subject` | `String` | What was checked: `datasource <name>`, `migrations`, `outbox <jobName>` (final). |
| `passed` | `bool` | Whether it allows traffic (final). |
| `detail` | `String?` | What was seen — `ok`, or the reason it does not pass (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* `<subject>: <detail>` — one line of the readiness body; `ok` or `failed` when there is no detail. |

### TomFrameworkReadinessAnalyzer

Answers readiness from the data sources, the migrations and the outboxes of
this process. `TomServer.start` installs it on `GET /ready` unless the
application installed a readiness analyzer of its own; an application with
further dependencies installs its own analyzer and asks this one first.

| Check | Ready when |
| --- | --- |
| every registered data source | it reports operational, and an SQL data source answers `SELECT 1` within `dataSourceTimeout`; a `delegateTo` alias is checked once, under its target |
| migrations, per target (`migrations <target>`) | the system schema's run of the last `migrateAll` call is not running and has not failed; a shared schema's or a tenant's is listed with its state and passes — the tenant is refused on its own; no call made passes as one `migrations` check, since a deployment whose schema a DBA or a job applies never calls it |
| every started `TomMessageOutbox` | its scheduler is running, and — when `maxOutboxWait` is set — no due message has waited longer |
| the deployment (`deployment`, listed only when it fails) | development fallbacks are not permitted (`isDevelopmentOrTestRuntime`), unless `readyWithDevelopmentFallbacks`; the detail names no reason |

- **Extends:** `TomHealthAnalyzer`

#### Constructors

```dart
TomFrameworkReadinessAnalyzer({
  Duration dataSourceTimeout = const Duration(seconds: 2),
  Duration? maxOutboxWait,
  bool readyWithDevelopmentFallbacks = false,
  DateTime Function()? clock,
})
```

`clock` is the time the outbox wait is measured against; it defaults to
`DateTime.now` and exists for tests.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `dataSourceTimeout` | `Duration` | How long an SQL data source may take to answer `SELECT 1`; also the deadline for reading an outbox's queue (final). |
| `maxOutboxWait` | `Duration?` | How long the oldest due message may wait before the server is not ready; `null`, the default, does not look at the backlog (final). Off by default because every node of a cluster delivers from the same queue: a backlog caused by a slow relay would take every node out of the load balancer at once, refusing the requests that are not waiting on a message at all. Set it where the outbox is the service's purpose. |
| `readyWithDevelopmentFallbacks` | `bool` | Whether a server that may take development fallbacks is ready all the same; `false`, the default, answers it not ready with the check `deployment: not ready for traffic (see the boot log)` (final). `TomServer.start` passes the server setting of that name. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `analyzeHealth` | `Future<TomHealthStatus> analyzeHealth(TomHealthCheck check)` | *(override)* Runs `checks(check)`; healthy when every check passed. The message is `ready` or `not ready`, then one line per check. |
| `checks` | `Future<List<TomReadinessCheck>> checks([TomHealthCheck? check])` | Every check, in the order the body lists them: the data sources, then migrations, then the started outboxes. Given a `check`, stops between the stages once it is cancelled: after the data sources it throws `TomHealthCheckCancelled` instead of asking the outboxes. |

## Enums

### TomHealthVerdict

Whether a deployment should be sent traffic. Two values, and deliberately not
three: HTTP offers a probe exactly two answers — send me traffic, or do not — so
a third verdict would either map to one of those two, making a distinction no
probe can act on, or invent a status code no orchestrator reads. Gradation
belongs in `TomHealthStatus.message`.

| Value | `statusCode` | Meaning |
| --- | --- | --- |
| `healthy` | `200` | Everything the analyzer checked answered. |
| `unhealthy` | `503` | Something did not. `503` is what takes a pod out of a load balancer and what a default probe already understands. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `statusCode` | `int` | The HTTP status a response carrying this verdict is answered with (final). |

## Global Functions and Constants

None — this module exposes no top-level functions or constants.
