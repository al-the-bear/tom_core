# Tom Core Kernel API Reference: Scheduling Module

A persistent, cluster-safe job scheduler: schedules that compute fire times, a
store that survives a restart, a lease lock that keeps two nodes off the same
run, and a tick loop that plans, claims, dispatches and retries.

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Schedules](#schedules)
  - [TomSchedule](#tomschedule)
  - [TomCronSchedule](#tomcronschedule)
  - [TomCalendarSchedule](#tomcalendarschedule)
  - [TomIntervalSchedule](#tomintervalschedule)
  - [TomOnceSchedule](#tomonceschedule)
  - [TomEventSchedule](#tomeventschedule)
- [Job definition](#job-definition)
  - [TomJobDefinition](#tomjobdefinition)
  - [TomJobTenants](#tomjobtenants)
  - [TomRetryPolicy](#tomretrypolicy)
  - [TomJobDispatcher](#tomjobdispatcher)
  - [TomWorkerPoolJobDispatcher](#tomworkerpooljobdispatcher)
  - [TomInlineJobDispatcher](#tominlinejobdispatcher)
  - [TomJobAlert](#tomjobalert)
  - [TomPermanentJobFailure](#tompermanentjobfailure)
- [Declarative jobs](#declarative-jobs)
  - [TomJobBase](#tomjobbase)
  - [TomScheduledJob](#tomscheduledjob)
  - [TomScheduledJobs](#tomscheduledjobs)
- [The run context](#the-run-context)
  - [TomJobRunContext](#tomjobruncontext)
  - [TomJobRunCommand](#tomjobruncommand)
- [The store](#the-store)
  - [TomJobRun](#tomjobrun)
  - [TomJobClaim](#tomjobclaim)
  - [TomJobStore](#tomjobstore)
  - [TomJobRunHistory](#tomjobrunhistory)
  - [TomJobStoreHistory](#tomjobstorehistory)
  - [TomJobBacklog](#tomjobbacklog)
  - [TomMemoryJobStore](#tommemoryjobstore)
  - [TomFileJobStore](#tomfilejobstore)
- [The lease lock](#the-lease-lock)
  - [TomLease](#tomlease)
  - [TomLeaseInfo](#tomleaseinfo)
  - [TomLeaseLock](#tomleaselock)
  - [TomOneShotResource](#tomoneshotresource)
  - [TomMemoryLeaseLock](#tommemoryleaselock)
  - [TomFileLeaseLock](#tomfileleaselock)
- [The scheduler](#the-scheduler)
  - [TomScheduler](#tomscheduler)
- [Enums](#enums)
  - [TomMissedWindowPolicy](#tommissedwindowpolicy)
  - [TomJobRunState](#tomjobrunstate)
  - [TomCalendarRule](#tomcalendarrule)
  - [TomJobAlertKind](#tomjobalertkind)
- [Exceptions and mixins](#exceptions-and-mixins)
- [Global Functions and Constants](#global-functions-and-constants)

## Overview

Sources: `lib/src/tombase/scheduling/schedule.dart`,
`lib/src/tombase/scheduling/job_definition.dart`, `lib/src/tombase/scheduling/scheduled_job.dart`, `lib/src/tombase/scheduling/job_run_context.dart`,
`lib/src/tombase/scheduling/job_store.dart`,
`lib/src/tombase/scheduling/lease_lock.dart`, `lib/src/tombase/scheduling/scheduler.dart`;
`lib/src/tombase/scheduling/file_job_store.dart` and
`lib/src/tombase/scheduling/file_lease_lock.dart` (`TomFileJobStore`,
`TomFileLeaseLock`), which import `dart:io` and are exported by the
`tom_core_kernel_io` library rather than the barrel.

The module separates four concerns that are usually tangled together:

- **When** — a `TomSchedule` answers one question, `nextFireAfter`, and knows
  nothing about jobs. Cron, calendar, interval, one-shot, and stream-driven
  variants all implement it.
- **What** — a `TomJobDefinition` binds a name and a schedule to a
  `TomCommand` factory, plus the retry, timeout, overlap and catch-up policy.
  Jobs can be written by hand or declared with the `@TomScheduledJob`
  annotation and discovered through reflection.
- **State** — a `TomJobStore` holds `TomJobRun` rows: one row per *window* for a
  windowed run, which is what makes planning idempotent across restarts and
  across a cluster, and one row per id for a run a component enqueues under an
  id of its own.
- **Exclusion** — a `TomLeaseLock` grants a time-limited, fenced (`token`-carrying)
  lease so exactly one node executes a given run.

`TomScheduler` composes them. A `tick()` recovers abandoned runs, plans the
windows each job is due for, claims what is due, acquires the lease, dispatches
through a `TomJobDispatcher` (inline or onto a worker pool), heartbeats the lease
while the work runs, and applies the retry policy on failure. Everything the
operator needs to know about arrives as a `TomJobAlert` on a `TomJobAlertSink`.

The delivery guarantee is **at-least-once**: a lease that lapses mid-execution is
visible (`TomJobAlertKind.leaseLost`) rather than silently tolerated. See
[`doc/scheduling/scheduling.md`](../scheduling/scheduling.md) for the narrative
treatment, including that window.

## Class Hierarchy

```text
TomSchedule  (abstract)
    ├── TomCronSchedule
    ├── TomCalendarSchedule
    ├── TomIntervalSchedule
    ├── TomOnceSchedule
    └── TomEventSchedule

TomJobTenants  (value — the tenants a job is planned for)

TomJobDispatcher  (abstract)
    ├── TomWorkerPoolJobDispatcher
    └── TomInlineJobDispatcher

TomJobStore  (abstract)
    └── TomMemoryJobStore  (implements TomJobStore, TomJobRunHistory)
            └── TomFileJobStore

TomJobBacklog  (value — one job's due, unclaimed runs)

TomLeaseLock  (abstract)
    ├── TomMemoryLeaseLock
    └── TomFileLeaseLock

TomOneShotResource  (extension type on String — the only argument forget accepts)

TomJobBase  (abstract, extends TomCommand)

TomScheduler  (implements TomClosable)

TomException
    ├── TomScheduleException
    └── TomScheduledJobException

TomPermanentFailure  (mixin)
    └── TomPermanentJobFailure  (implements Exception)
```

## Schedules

### TomSchedule

The "when" contract. A schedule computes fire times and knows nothing about
jobs, runs, or the scheduler.

- **Extends:** none (abstract class)

#### Constructors

```dart
const TomSchedule()
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `isClockDriven` | `bool` | Whether fire times come from the clock (getter, default `true`); `false` for a schedule driven by an external stream. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `nextFireAfter` | `DateTime? nextFireAfter(DateTime from)` | The first fire time strictly after `from`, or `null` if the schedule will never fire again. Answered in `from`'s zone; for the wall-clock kinds (cron, calendar) that zone also decides what the fields *mean*. |
| `describe` | `String describe()` | A short human-readable form, used in logs and alerts. |
| `toString` | `String toString()` | *(override)* Delegates to `describe`. |

### TomCronSchedule

A five-field cron expression (`minute hour day-of-month month day-of-week`),
with the usual `@hourly`/`@daily`/… macros and three-letter month and day names.
Parsing is eager: a malformed field throws `TomScheduleException` at
construction rather than at the first tick.

- **Extends:** `TomSchedule`

#### Constructors

```dart
factory TomCronSchedule(String expression)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `expression` | `String` | The expression as given. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `nextFireAfter` | `DateTime? nextFireAfter(DateTime from)` | *(override)* Searches forward for a matching minute. Returns `null` only for an expression that can never match (e.g. February 30th): the nine-year horizon clears the widest gap a satisfiable expression can produce, the eight years between February 29th 2096 and 2104. |
| `describe` | `String describe()` | *(override)* `cron(<expression>)`. |

### TomCalendarSchedule

Month-grid recurrences that cron cannot express: "the last day of the month",
"the third Tuesday", "every quarter". Negative `dayOfMonth` counts back from the
end; `ordinal` of `-1` means "the last" occurrence.

- **Extends:** `TomSchedule`

#### Constructors

```dart
factory TomCalendarSchedule.dayOfMonth(
  int dayOfMonth, {
  int hour = 0,
  int minute = 0,
  int monthInterval = 1,
  int anchorMonth = 1,
})

factory TomCalendarSchedule.weekdayOfMonth({
  required int weekday,
  required int ordinal,
  int hour = 0,
  int minute = 0,
  int monthInterval = 1,
  int anchorMonth = 1,
})
```

Both validate eagerly and throw `TomScheduleException` on an out-of-range value
(`dayOfMonth` `1..31` or `-1..-31`, `weekday` `DateTime.monday..DateTime.sunday`,
`ordinal` `1..5` or `-1`).

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `rule` | `TomCalendarRule` | Which of the two forms this schedule uses, and therefore which fields below are set. The fields the rule does not use are `null`, never a stand-in value. |
| `dayOfMonth` | `int?` | Day of month; negative counts back from the month's end. `null` under `weekdayOfMonth`. |
| `weekday` | `int?` | `DateTime.monday`…`DateTime.sunday`. `null` under `dayOfMonth`. |
| `ordinal` | `int?` | Which occurrence of `weekday` in the month; `-1` for the last. `null` under `dayOfMonth`. |
| `monthInterval` | `int` | Fire every *n*-th month (1 = monthly, 3 = quarterly). |
| `anchorMonth` | `int` | The month the interval grid is aligned to. |
| `hour` | `int` | Fire hour. |
| `minute` | `int` | Fire minute. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `nextFireAfter` | `DateTime? nextFireAfter(DateTime from)` | *(override)* Walks forward month by month within the search horizon — 108 months, the same nine years `TomCronSchedule` uses, since a yearly rule anchored on February can name the 29th. |
| `describe` | `String describe()` | *(override)* A readable rendering of the rule. |

### TomIntervalSchedule

Fires every `period`, on a grid aligned to `anchor` — so fire times are
reproducible across processes and machines rather than depending on when a
particular process happened to start.

- **Extends:** `TomSchedule`

#### Constructors

```dart
TomIntervalSchedule(Duration period, {DateTime? anchor})
```

`anchor` defaults to the Unix epoch. A non-positive `period` throws
`TomScheduleException`.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `period` | `Duration` | The gap between consecutive fire times. |
| `anchor` | `DateTime` | The instant the grid is aligned to. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `nextFireAfter` | `DateTime? nextFireAfter(DateTime from)` | *(override)* The next grid point after `from`. |
| `describe` | `String describe()` | *(override)* `interval(<period>)`. |

### TomOnceSchedule

Fires exactly once, at `at`, and never again.

- **Extends:** `TomSchedule`

#### Constructors

```dart
const TomOnceSchedule(DateTime at)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `at` | `DateTime` | The single fire instant. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `nextFireAfter` | `DateTime? nextFireAfter(DateTime from)` | *(override)* `at` when it is still ahead, otherwise `null` — which is what raises `TomJobAlertKind.neverFires` for a deadline restored after its moment has passed. |
| `describe` | `String describe()` | *(override)* `once(<ISO-8601 UTC>)`. |

### TomEventSchedule

Not clock-driven at all: windows come from a `Stream`, so a job can be triggered
by something external while still getting the store, retry and lease machinery.

- **Extends:** `TomSchedule`

#### Constructors

```dart
const TomEventSchedule(Stream<Object?> events, {String sourceName = 'event'})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `events` | `Stream<Object?>` | The trigger stream; each element becomes a run's `payload`. |
| `sourceName` | `String` | A label for logs and alerts. |
| `isClockDriven` | `bool` | *(override)* Always `false`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `nextFireAfter` | `DateTime? nextFireAfter(DateTime from)` | *(override)* Always `null` — there is no clock to consult. |
| `describe` | `String describe()` | *(override)* `event(<sourceName>)`. |

## Job definition

### TomJobDefinition

The "what": a named schedule plus the command factory to run, and the policy
around it.

#### Constructors

```dart
TomJobDefinition({
  required String name,
  required TomSchedule schedule,
  required TomCommand Function(TomJobRun run) body,
  TomRetryPolicy retryPolicy = const TomRetryPolicy(),
  Duration timeout = const Duration(minutes: 5),
  TomMissedWindowPolicy missedWindowPolicy = TomMissedWindowPolicy.runOnce,
  int catchUpLimit = 10,
  bool allowOverlap = false,
  bool requestsRecovery = false,
  int priority = 0,
  TomJobTenants? tenants,
})
```

Validates eagerly, throwing `TomScheduleException` for an empty `name`, a
`catchUpLimit` below 1, a non-positive `timeout`, or `tenants` on a job that
is not clock-driven (`schedule.job.tenants_not_clock_driven`). It also calls
`retryPolicy.validate(name)`, so an out-of-range retry policy is rejected here
rather than at the constructor that built it — see `TomRetryPolicy.validate`.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `name` | `String` | The job's unique name; also the store and lease key. |
| `schedule` | `TomSchedule` | When it fires. |
| `body` | `TomCommand Function(TomJobRun run)` | Builds the command for one run — a factory, not an instance, so each run gets a fresh command. |
| `retryPolicy` | `TomRetryPolicy` | Attempts and backoff. |
| `timeout` | `Duration` | Per-attempt time limit. A timed-out attempt is failed and retried, but its body — which cannot be cancelled — keeps its job (or, with `allowOverlap`, its run) held, including the cluster lease, until it settles; the retry waits for it. |
| `missedWindowPolicy` | `TomMissedWindowPolicy` | What to do about windows that elapsed while nothing was running. |
| `catchUpLimit` | `int` | Upper bound on windows enqueued in one catch-up. |
| `allowOverlap` | `bool` | Whether a second run may start while one is still in flight. |
| `requestsRecovery` | `bool` | Whether a run interrupted mid-execution may be re-queued — opt-in, because re-running could repeat work already done. |
| `priority` | `int` | How urgent the job's runs are: among runs due at the same moment, a higher priority is claimed first. Copied onto each run when it is planned; it orders the claim only and never pre-empts a running run. |
| `tenants` | `TomJobTenants?` | The tenants the job is planned for, once each, every run built and executed in its tenant; `null` (the default) for one run of no tenant per window. Clock-driven jobs only: an event job's run belongs to its event's tenant. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* Name and schedule description. |

### TomJobTenants

The tenants a clock-driven job is planned for — the declaration that replaces
a body looping over the tenants. At every pass the scheduler asks
`TomScheduler.tenantsFor` for the active tenants of `types` and plans each
one's windows on its own, anchored on its own history
(`TomJobStore.lastWindow(tenant:)`): a tenant onboarded later starts with its
next window, and a suspended tenant's windows are not planned while it is
suspended — once resumed, its missed windows are caught up per the job's
`TomMissedWindowPolicy`. With `system` the job is also planned once outside
any tenant. Without a resolver installed — a deployment without tenancy — the
job is planned once, outside any tenant.

#### Constructors

```dart
const TomJobTenants({List<String> types = const [], bool system = false})
```

`const`, so it can be given in a `@TomScheduledJob` annotation.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `types` | `List<String>` | The tenant types the job runs for; empty for every type. |
| `system` | `bool` | Whether the job also runs once outside any tenant. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* The types, and whether the system is included. |

### TomRetryPolicy

Exponential backoff with jitter.

#### Constructors

```dart
const TomRetryPolicy({
  int maxAttempts = 3,
  Duration initialBackoff = const Duration(seconds: 30),
  double multiplier = 2.0,
  Duration maxBackoff = const Duration(minutes: 30),
  double jitter = 0.1,
})
```

The constructor checks nothing, and has to stay that way: a policy appears as a
`@TomScheduledJob(retry: …)` argument, Dart requires annotation arguments to be
compile-time constants, and a `const` constructor has no body to throw from. The
ranges are enforced by `validate`, which `TomJobDefinition` calls — the point
every policy passes through on its way into a scheduler, and the only one where
a job name exists to name in the message.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `none` | `TomRetryPolicy` | One attempt; a failure is final. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `maxAttempts` | `int` | Total attempts, including the first. At least 1. |
| `initialBackoff` | `Duration` | Delay before attempt 2. Non-negative; zero retries at once. |
| `multiplier` | `double` | Growth factor per attempt. At least 1; exactly 1 is a constant delay. |
| `maxBackoff` | `Duration` | Ceiling on the delay, jitter included; the curve plateaus at `maxBackoff / (1 + jitter)`. Positive. |
| `jitter` | `double` | Random fraction added to each delay, so retries across a cluster spread out. `0`-`1`; `0` disables it. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `allowsRetryAfter` | `bool allowsRetryAfter(int attempt)` | Whether another attempt is permitted after `attempt`. |
| `backoffFor` | `Duration backoffFor(int attempt, [Random? random])` | The delay before the given attempt, jitter applied, never above `maxBackoff`. Without a `Random`, the unjittered low end. |
| `validate` | `void validate(String job)` | Throws a `schedule.retry.*` `TomScheduleException` if a field is out of range, naming `job`. Called by `TomJobDefinition`. |
| `toString` | `String toString()` | *(override)* The policy's parameters. |

### TomJobDispatcher

How a job's command is executed. Separating this from the scheduler is what lets
the same job definition run inline in a test and on a worker pool in production.

- **Extends:** none (abstract class)

#### Constructors

```dart
const TomJobDispatcher()
```

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `dispatch` | `Future<Object?> dispatch(TomCommand command)` | Executes the command and returns its result. |
| `close` | `void close()` | Releases dispatcher-owned resources; a no-op by default. |

### TomWorkerPoolJobDispatcher

Dispatches onto a `TomWorkerPool`, so job bodies run in worker isolates.

- **Extends:** `TomJobDispatcher`

#### Constructors

```dart
const TomWorkerPoolJobDispatcher(TomWorkerPool pool, {bool ownsPool = false})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `pool` | `TomWorkerPool` | The pool commands are executed on. |
| `ownsPool` | `bool` | Whether `close` should also close the pool. |

### TomInlineJobDispatcher

Executes the command directly in the calling isolate. The straightforward choice
for tests and single-process deployments.

- **Extends:** `TomJobDispatcher`

#### Constructors

```dart
const TomInlineJobDispatcher()
```

### TomJobAlert

A failure — or a cluster event — worth telling somebody about. Everything the
scheduler wants an operator to know arrives as one of these on the
`TomJobAlertSink`.

#### Constructors

```dart
const TomJobAlert({
  required String jobName,
  required TomJobAlertKind kind,
  TomJobRun? run,
  Object? error,
  StackTrace? stackTrace,
  DateTime? retryAt,
  int missedWindows = 0,
  TomSchedule? schedule,
  TomLease? lease,
  String? tenant,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `jobName` | `String` | The job the alert concerns. |
| `kind` | `TomJobAlertKind` | What happened. |
| `run` | `TomJobRun?` | The run involved, when there is one. |
| `error` | `Object?` | The failure, for the failure kinds. |
| `stackTrace` | `StackTrace?` | The accompanying stack trace. |
| `retryAt` | `DateTime?` | When the next attempt is due, for `attemptFailed`. |
| `missedWindows` | `int` | How many windows were skipped, for `windowsMissed`. |
| `schedule` | `TomSchedule?` | The schedule, for `neverFires`. |
| `lease` | `TomLease?` | The lease involved, for the lease kinds. |
| `tenant` | `String?` | The tenant whose windows were missed, for `windowsMissed` of a job planned per tenant; `null` otherwise. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `describe` | `String describe()` | A one-line description suitable for a log line or notification body. |
| `toString` | `String toString()` | *(override)* Delegates to `describe`. |

### TomPermanentJobFailure

Thrown by a job body to say "do not retry this" — the retry policy is skipped and
the run fails terminally. Carries the `TomPermanentFailure` mixin, which is the
marker the scheduler actually tests for, so an application exception can opt in
by mixing it in rather than by wrapping.

- **Implements:** `Exception`, `TomPermanentFailure`

#### Constructors

```dart
const TomPermanentJobFailure(String message, {Object? cause})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `message` | `String` | Why the failure is permanent. |
| `cause` | `Object?` | The underlying error, if any. |

## Declarative jobs

### TomJobBase

The base class for an annotation-declared job. A job is a `TomCommand` — that is
what the dispatcher runs — with the run it was created for injected.

- **Extends:** `TomCommand` (abstract)

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `run` | `TomJobRun` | The run this instance was built for. Assigned by `TomScheduledJobs` after construction and before `execute`; reading it on a hand-built instance throws (`late final`). |

### TomScheduledJob

The annotation that declares a class a scheduled job. It carries what
`TomJobDefinition` takes as constructor arguments, with one difference forced by
Dart: a `TomSchedule` is not a constant, so the trigger is declared by four
**mutually exclusive** fields — `cron`, `interval`, `calendar`, `event` — of
which exactly one must be set. Setting none, or two, is a scan-time error.

The class must also carry `@tomReflector`; a job absent from the reflection build
is not discoverable at all.

#### Constructors

```dart
const TomScheduledJob({
  String? name,
  String? cron,
  Duration? interval,
  String? calendar,
  bool event = false,
  TomRetryPolicy retry = const TomRetryPolicy(),
  Duration timeout = const Duration(minutes: 5),
  TomMissedWindowPolicy missedWindow = TomMissedWindowPolicy.runOnce,
  int catchUpLimit = 10,
  bool allowOverlap = false,
  bool requestsRecovery = false,
  int priority = 0,
  TomJobTenants? tenants,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `name` | `String?` | The job name; defaults to the class name. |
| `cron` | `String?` | A cron expression trigger. |
| `interval` | `Duration?` | A fixed-interval trigger. |
| `calendar` | `String?` | A calendar-rule trigger in textual form (e.g. last day of month, third Tuesday). |
| `event` | `bool` | Declares a stream-driven trigger; the stream is supplied at discovery time. |
| `retry`, `timeout`, `missedWindow`, `catchUpLimit`, `allowOverlap`, `requestsRecovery`, `priority`, `tenants` | — | The `TomJobDefinition` policy fields, verbatim. |

### TomScheduledJobs

Turns `@TomScheduledJob`-annotated classes into registered jobs. A static-only
namespace; the constructor is private.

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `discover` | `static List<TomJobDefinition> discover({Stream<Object?>? Function(String jobName)? eventSource, bool Function(ClassMirror candidate)? where})` | Scans the reflected classes and builds a definition per annotated job. `eventSource` supplies the stream for `event: true` jobs; `where` narrows the scan. Validation failures throw `TomScheduledJobException` at scan time. |
| `registerAll` | `static List<TomJobDefinition> registerAll(TomScheduler scheduler, {Stream<Object?>? Function(String jobName)? eventSource, bool Function(ClassMirror candidate)? where})` | Discovers, validates the whole scan, then registers. Refuses to overwrite a name the scheduler already knows. Returns what it registered. |

## The run context

### TomJobRunContext

What a running job body may ask of its run: the checkpoint it starts from, and
a way to record a new one. The scheduler runs every body inside one, whichever
dispatcher runs it; across a worker-isolate hop a save travels to the
scheduler's isolate through a port and completes once it is stored.

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `current` | `static TomJobRunContext? get current` | The context of the run the calling code executes, or `null` outside a job body. |
| `require` | `static TomJobRunContext require()` | The current context; throws a `schedule.run_context.missing` `TomScheduleException` outside a job body. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `runId` | `String` | The run's id. |
| `jobName` | `String` | The run's job. |
| `checkpoint` | `Map<String, Object?>?` | The checkpoint handed to this attempt, or the last one it saved; `null` when there is none. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `saveCheckpoint` | `Future<bool> saveCheckpoint(Map<String, Object?>? checkpoint)` | Stores the map as the run's progress (`null` clears it). `true` once stored; `false` when the run is no longer this attempt's (lease lost, attempt timed out) — the body should stop. Throws `schedule.job.checkpoint` for a map that is not JSON-encodable and `schedule.job.checkpoint_failed` when the store could not write it. |

### TomJobRunCommand

The command the scheduler dispatches around every body: runs `inner` inside a
`TomJobRunContext` for one attempt, as work of its own — in a new trace whose id
is the attempt's request id (`TomRequestId.runRoot`). With a tracer installed
(`TomTracing`) the attempt is that trace's first span, `job <jobName>`, with
`tom.job.name` and `tom.job.run_id`.

- **Extends:** `TomCommand`

#### Constructors

```dart
TomJobRunCommand({
  required TomCommand inner,
  required String runId,
  required String jobName,
  required Map<String, Object?>? checkpoint,
  required SendPort saves,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `inner` | `TomCommand` | The body. |
| `runId` | `String` | The run. |
| `jobName` | `String` | The run's job. |
| `checkpoint` | `Map<String, Object?>?` | The checkpoint the attempt starts from. |
| `saves` | `SendPort` | Where saves are sent: each message is `(checkpoint, replyPort)`, answered `true`/`false`, or `(key, message)` when storing failed. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `execute` | `Future<Object?> execute()` | *(override)* Runs `inner` under `TomRequestId.runRoot` — a new trace, its trace id the request id every log line of the attempt carries — in a zone carrying the context; with a tracer installed, as the span `job <jobName>`. |

## The store

### TomJobRun

One row per *window* for a windowed run — which is what makes planning
idempotent across restarts and across a cluster. A run a component enqueues
under an id of its own (`windowed: false`) is keyed by its id and takes no
window.

- **Serialization:** JSON round-trip via `toJson` / `TomJobRun.fromJson`.

#### Constructors

```dart
TomJobRun({
  required String id,
  required String jobName,
  required DateTime scheduledFor,
  required DateTime runAt,
  TomJobRunState state = TomJobRunState.pending,
  int attempt = 1,
  String? claimedBy,
  DateTime? claimedAt,
  int claimToken = 0,
  DateTime? startedAt,
  String? lastError,
  DateTime? completedAt,
  Object? payload,
  String? tenant,
  int priority = 0,
  Map<String, Object?>? checkpoint,
  bool windowed = true,
})

factory TomJobRun.fromJson(Map<String, Object?> map)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | Unique run id. |
| `jobName` | `String` | The job this run belongs to. |
| `scheduledFor` | `DateTime` | The window this run *is* — the idempotence key together with `jobName` and `tenant` for a windowed run. For a run enqueued under an id of its own, the instant it was enqueued for, which identifies nothing. |
| `runAt` | `DateTime` | When the run becomes due (moves out on a retry backoff). |
| `state` | `TomJobRunState` | `pending` / `running` / `succeeded` / `failed`. |
| `attempt` | `int` | 1-based attempt counter. |
| `claimedBy` | `String?` | The owner id that claimed the run. |
| `claimedAt` | `DateTime?` | When the claim was last heard from — the heartbeat, and the basis for the abandonment check. `renewClaim` moves it. |
| `claimToken` | `int` | Which claim of this run is current: strictly increasing across claims, never reset, and untouched by `renewClaim`. The fencing token of `TomJobClaim`, and the counterpart of `TomLease.token`. |
| `startedAt` | `DateTime?` | When execution actually began; `null` means nothing has run yet. |
| `lastError` | `String?` | The most recent failure text. |
| `completedAt` | `DateTime?` | When the run reached a terminal state. |
| `payload` | `Object?` | The trigger payload, for event-driven runs. Must be JSON-encodable — `enqueue` refuses anything else. |
| `tenant` | `String?` | The tenant the run belongs to, or `null` for a run of no tenant. The scheduler runs the body inside it (`TomTenantContext`) and keeps each tenant's windows apart. Round-trips through `toJson` / `fromJson`. |
| `priority` | `int` | Copied from `TomJobDefinition.priority` when planned; `claimDue` takes higher priorities first. |
| `checkpoint` | `Map<String, Object?>?` | The progress the run last saved through `TomJobRunContext.saveCheckpoint`, kept across retries and recovery and handed to the next attempt. JSON-native values only. |
| `windowed` | `bool` | Whether the run realises a window: one run per job, tenant and `scheduledFor`, found with `TomJobStore.findWindow`. `true` (the default) for the runs the scheduler plans — a schedule's windows, an event's instant of arrival. `false` for a run a component enqueues under an id of its own (the messaging outbox, the bus relay, the saga orchestrator, the notification digests): its id is its idempotence key, found with `findRun`, and two such runs of one job and tenant enqueued in the same instant are two runs. JSON key `windowed`; absent reads as `true`. |
| `isFinished` | `bool` | Whether `state` is terminal (getter). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `isDue` | `bool isDue(DateTime now)` | Whether this run is pending and `runAt` has arrived. |
| `toJson` | `Map<String, Object?> toJson()` | The persisted form. |
| `toString` | `String toString()` | *(override)* Id, job, window, state, attempt. |

### TomJobClaim

A ticket proving that one particular claim of a run was won. `claimDue` issues
one per run it hands over, and every transition out of a claim takes the ticket
rather than the run — the same arrangement `TomLeaseLock` uses, so a caller
cannot record an outcome for work it did not claim.

What it identifies is neither the run nor the node but *this claim of this run*.
The owner alone is insufficient, because a node can re-claim a run it previously
lost; the fence is therefore `token`, which rises on every claim and never
repeats. `TomJobRun.claimedAt` cannot serve in its place: it is the heartbeat and
`renewClaim` moves it, so a ticket fenced on it would be invalidated by the first
heartbeat of the attempt it certifies.

#### Constructors

```dart
const TomJobClaim(TomJobRun run, String owner, int token)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `run` | `TomJobRun` | The run this ticket was issued for. |
| `owner` | `String` | The node the claim was won by. |
| `token` | `int` | The value of `TomJobRun.claimToken` this claim wrote. |
| `id` | `String` | The run's id (getter). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `holds` | `bool holds(TomJobRun stored)` | Whether `stored` is still held under this claim — the fence every transition checks. |
| `toString` | `String toString()` | *(override)* Run id, owner and token. |

### TomJobStore

The persistence contract. Its methods are the vocabulary of the tick loop.

**A transition out of a claim records a run; it never creates one, and never
overrules another claimant.** `release`, `markStarted`, `renewClaim`, `complete`
and `fail` are all no-ops unless the store still holds the run, still holds it as
`running`, *and* still holds it under the `TomJobClaim` being presented.

The first two conditions guard against a run the store has since finished,
re-queued or dropped by `purgeFinished`: writing back would overrule the node
that owns the run now, or resurrect a purged row with a freshly stamped
`completedAt` that restarts its retention clock and so survives every later
cutoff. The third guards the case state alone cannot see — a node partitioned
past its lease timeout returns to a run that `recoverAbandoned` re-queued and a
peer re-claimed, so the row is `running` and every state check passes while the
outcome belongs to an attempt nobody is waiting for. The check costs nothing when
nothing went wrong, and it is what makes the five safe to call without first
re-reading the store.

- **Kind:** abstract class, used as an interface.
- **Implemented by:** `TomMemoryJobStore` — and so by `TomFileJobStore`

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `encodePayload` | `static String? encodePayload(TomJobRun run)` | The JSON text a durable store writes for the run's payload, and the contract's definition of "JSON-encodable". Throws a `schedule.job.payload` `TomScheduleException` naming the job and the offending type. Every `enqueue` calls it — including the in-memory one, which has nothing to write, so that a payload fails on the developer's machine rather than on the first deployment with a database. |
| `encodeCheckpoint` | `static String? encodeCheckpoint(TomJobRun run, Map<String, Object?>? checkpoint)` | The JSON text a store writes for a checkpoint; throws a `schedule.job.checkpoint` `TomScheduleException` for one that is not JSON-encodable. Every `saveCheckpoint` calls it before writing. |
| `isRecoverable` | `static bool isRecoverable(TomJobRun run, bool Function(String jobName)? requestsRecovery)` | Whether an abandoned run may be re-queued: always, if it never started; otherwise only if its job opted in. |
| `recoveryDeclinedError` | `static const String` | The operator-facing text recorded against a run that was interrupted and deliberately not re-queued — a constant so it reads identically whichever store wrote it. |
| `tenantRemovedError` | `static const String` | What a run cancelled by `cancelTenantRuns` records as its `lastError`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `enqueue` | `Future<void> enqueue(TomJobRun run)` | Adds a run, or replaces the run recorded under its id. Idempotence is the caller's job — via `findWindow` for a windowed run, via `findRun` for one enqueued under an id of its own. Throws `schedule.job.payload` — **before** changing the queue — when `payload` is not JSON-encodable. |
| `findRun` | `Future<TomJobRun?> findRun(String id)` | The run recorded under `id`, in any state, or `null`. A component that enqueues runs under ids of its own — the messaging outbox keys a run by its message — asks this before enqueueing, so the same id submitted again after its run finished does not run twice. A run removed by `purgeFinished` is not found. |
| `findWindow` | `Future<TomJobRun?> findWindow(String jobName, DateTime scheduledFor, {String? tenant})` | The existing windowed run for a window of `tenant` (`null` for runs of no tenant), if it was already planned. A window belongs to one tenant: the same instant for two tenants is two windows. A run with `windowed: false` takes no window and is never answered. |
| `lastWindow` | `Future<DateTime?> lastWindow(String jobName, {String? tenant})` | The most recent window planned for a job in `tenant` (`null` for the runs of no tenant), among its windowed runs, whatever their outcome — where catch-up resumes from. A job planned per tenant is anchored per tenant. |
| `claimDue` | `Future<List<TomJobClaim>> claimDue(DateTime now, String owner, {int limit = 16, bool Function(TomJobRun run)? accept})` | Atomically claims up to `limit` due runs for `owner`, returning one ticket per run won. Takes runs by descending `priority`, insertion order among equals, and skips the runs of paused jobs. |
| `release` | `Future<void> release(TomJobClaim claim)` | Hands a claimed run back to `pending` **without** charging an attempt — the voluntary counterpart of `recoverAbandoned`, so lease contention cannot drain a retry budget. |
| `markStarted` | `Future<void> markStarted(TomJobClaim claim, DateTime now)` | Records that execution began. |
| `renewClaim` | `Future<void> renewClaim(TomJobClaim claim, DateTime now)` | Heartbeats a claim so it is not judged abandoned. The ticket is unchanged: a renewal extends the claim rather than starting a new one. |
| `saveCheckpoint` | `Future<bool> saveCheckpoint(TomJobClaim claim, Map<String, Object?>? checkpoint)` | Stores the run's progress (`null` clears it). Fenced like the transitions: `false`, nothing written, unless the store still holds the run as `running` under the claim. |
| `complete` | `Future<void> complete(TomJobClaim claim, DateTime now)` | Marks the run succeeded. Calling it twice records the first completion only, so a duplicate outcome cannot extend the run's retention. |
| `fail` | `Future<void> fail(TomJobClaim claim, String error, DateTime now, {DateTime? retryAt})` | Records a failure; a `retryAt` schedules another attempt, its absence makes the failure terminal. Guarded like `complete`, and doubly so on the retrying branch: it charges an attempt. |
| `recoverAbandoned` | `Future<List<TomJobRun>> recoverAbandoned(DateTime now, Duration leaseTimeout, {bool Function(String jobName)? requestsRecovery})` | Reclaims runs left `running` by a holder that vanished, without charging an attempt. Returns every run it changed, so the caller can alert on each. |
| `all` | `Future<List<TomJobRun>> all()` | Every held run, in insertion order — diagnostics and tests. |
| `purgeFinished` | `Future<int> purgeFinished(DateTime before)` | Deletes terminal runs completed before `before`; returns the count. |
| `cancelTenantRuns` | `Future<int> cancelTenantRuns(String tenant, DateTime now)` | Cancels the pending runs of `tenant` — the tenant was removed: each becomes `failed` with `tenantRemovedError`, so it never runs and its record stays. A run already executing finishes. Answers how many were cancelled. |
| `purgeTenant` | `Future<int> purgeTenant(String tenant)` | Deletes every run of `tenant`, finished or not — the tenant is purged. Answers how many were deleted. |
| `pauseJob` | `Future<void> pauseJob(String jobName, DateTime now)` | Holds the job's runs out of `claimDue` on every node sharing the store, until `resumeJob`. A second pause keeps the first instant; a running run is untouched. |
| `resumeJob` | `Future<void> resumeJob(String jobName)` | Ends the pause; a no-op for a job that is not paused. |
| `pausedJobs` | `Future<Map<String, DateTime>> pausedJobs()` | The paused jobs and when each was paused. |
| `backlog` | `Future<List<TomJobBacklog>> backlog(DateTime now)` | The runs due at `now` that nobody has claimed — `pending` with `runAt` at or before `now` — grouped per job: how many, and since when the oldest has been due. A job with nothing due is absent, and so is a paused job. The scheduler reports it as the `tom_job_backlog` and `tom_job_backlog_age_seconds` gauges; a backlog that does not drain is the signal that no node is taking the job's work, which a start-lag histogram cannot give, because a run nobody starts records no lag. |

### TomJobRunHistory

The run history of a job store, an interface beside `TomJobStore`: the memory,
file and SQL stores implement it. Read it through `store.lastSuccess(...)`
(`TomJobStoreHistory`), which answers `null` for a store that keeps none.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `lastSuccess` | `Future<TomJobRun?> lastSuccess(String jobName, {String? tenant, bool anyTenant = false})` | The latest run of the job that succeeded (the greatest by `tomCompareSuccesses`) in `tenant`, or in any tenant with `anyTenant`; `null` when none ever did. A purge does not lose it. The scheduler's `tom_job_last_success_timestamp_seconds`. |

### TomJobStoreHistory

An extension on `TomJobStore`: `lastSuccess` on any store.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `lastSuccess` | `Future<TomJobRun?> lastSuccess(String jobName, {String? tenant, bool anyTenant = false})` | The store's `TomJobRunHistory.lastSuccess` when it keeps the history; else `null`. |

### TomJobBacklog

The due, unclaimed runs of one job — one element of what `TomJobStore.backlog`
answers.

#### Constructors

```dart
const TomJobBacklog({required String jobName, required int due, required DateTime oldestDueAt})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `jobName` | `final String` | The job. |
| `due` | `final int` | How many of its runs are due and unclaimed; at least 1. |
| `oldestDueAt` | `final DateTime` | When the oldest of them became due — its `runAt`, so a backed-off retry counts from its retry time, not its window. |

### TomMemoryJobStore

An in-process store — the default for tests and single-process use.

- **Implements:** `TomJobStore`, `TomJobRunHistory`

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `onMutated` | `void onMutated()` | Hook called after every mutation; the extension point `TomFileJobStore` uses to learn that an operation changed the queue and must be written back. |
| `snapshotSync` | `List<TomJobRun> snapshotSync()` | A synchronous copy of the held runs. |
| `pausedSync` | `Map<String, DateTime> pausedSync()` | A synchronous copy of the paused jobs. |
| `purgedSuccessesSync` | `List<TomJobRun> purgedSuccessesSync()` | A synchronous copy of the latest purged success of each job and tenant — what keeps `lastSuccess` answering after `purgeFinished`. |
| `replaceAll` | `void replaceAll(Iterable<TomJobRun> runs, [Map<String, DateTime> paused = const {}, Iterable<TomJobRun> purgedSuccesses = const []])` | Replaces the runs, the paused jobs and the purged successes wholesale (used when loading). |
| `findRun` | `Future<TomJobRun?> findRun(String id)` | *(override)* The held run under `id`, or `null`. |
| `backlog` | `Future<List<TomJobBacklog>> backlog(DateTime now)` | *(override)* One pass over the held runs, counting those `isDue(now)` per job — paused jobs left out — and keeping the earliest `runAt`. |
| `cancelTenantRuns` | `Future<int> cancelTenantRuns(String tenant, DateTime now)` | *(override)* Fails the tenant's pending runs with `TomJobStore.tenantRemovedError`. |
| `purgeTenant` | `Future<int> purgeTenant(String tenant)` | *(override)* Drops every held run of the tenant. |

### TomFileJobStore

Adds durability by writing the whole store to a JSON file on every mutation, so
a restart resumes where it left off. The file is a single JSON object — `runs`,
an array of run objects, and `paused`, the paused jobs with the instant each was
paused — not an append-per-record log, so it is always rewritten in full and is
only ever wholly valid or wholly discarded.

The write is atomic: the new queue is staged in a sibling `<path>.<pid>.tmp` and
renamed over the target. An interrupted write therefore leaves the previous
queue intact rather than a truncated file — which the loader, being deliberately
forgiving of corruption, would otherwise read back as an *empty* queue. The
process id in the staging name keeps two nodes on a shared mount from publishing
each other's partial writes; strays are ignored on load.

Several stores over one file — processes on one host or a shared mount, isolates
in one process — share one queue. Every operation (all twenty `TomJobStore`
methods, `all()` and `backlog()` included) holds an exclusive mutex, a `TomFileLeaseLock` on
the sibling directory `<path>.lock` with a 30-second lease, re-reads the file,
applies itself and writes the file back if it changed anything. A claim is
therefore atomic across every store on the file, and the in-memory queue is only
a working copy — `snapshotSync()` returns it as of the last operation.

A file that is damaged anyway — by an older build, a failing disk, a hand-edit —
never makes the constructor throw, because the store is built during startup
wiring. It is instead reported at error level through `tomLog`, moved aside to
`<path>.corrupt`, and whatever decoded is written back. Partial damage is
handled the same way and the dropped runs are counted, since a queue that lost
half its entries otherwise reads as one that had been drained. There is a single
`.corrupt` file; a second corruption replaces it and the report says so.

- **Extends:** `TomMemoryJobStore`

#### Constructors

```dart
TomFileJobStore(String path)
```

Loads any previously persisted runs at construction. Writes to `path` only when
what it finds there is damaged — the one case where constructing a store has an
effect on disk, and the price of a salvage that survives the next restart.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `file` | `File` | The backing file. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `findRun` | `Future<TomJobRun?> findRun(String id)` | *(override)* The in-memory answer, taken under the file mutex. |
| `backlog` | `Future<List<TomJobBacklog>> backlog(DateTime now)` | *(override)* The in-memory answer, taken under the file mutex after re-reading the file, so it counts what every store on the file has enqueued and claimed. |
| `cancelTenantRuns` | `Future<int> cancelTenantRuns(String tenant, DateTime now)` | *(override)* The in-memory cancellation, under the file mutex. |
| `purgeTenant` | `Future<int> purgeTenant(String tenant)` | *(override)* The in-memory purge, under the file mutex. |

## The lease lock

### TomLease

A granted, time-limited claim on a resource. The `token` is a **fence**: it
increases with every grant, so a holder that wakes up after its lease lapsed can
be told its claim is stale.

#### Constructors

```dart
const TomLease({
  required String resource,
  required String owner,
  required int token,
  required DateTime acquiredAt,
  required DateTime expiresAt,
})

factory TomLease.fromJson(Map<String, Object?> map)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `resource` | `String` | What is locked. |
| `owner` | `String` | Who holds it. |
| `token` | `int` | Monotonic fencing token. |
| `acquiredAt` | `DateTime` | When it was granted. |
| `expiresAt` | `DateTime` | When it lapses unless renewed. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `isExpiredAt` | `bool isExpiredAt(DateTime now)` | Whether the lease has lapsed at `now`. |
| `remainingAt` | `Duration remainingAt(DateTime now)` | Time left before expiry. |
| `toJson` | `Map<String, Object?> toJson()` | The persisted form. |
| `toString` | `String toString()` | *(override)* Resource, owner, token and expiry. |

### TomLeaseInfo

The answer to "what is the state of this resource" — which is more than
held/free, because a lease can lapse without ever being released.

#### Constructors

```dart
const TomLeaseInfo({
  required String resource,
  required TomLease? lease,
  required bool isHeld,
  bool wasReleased = false,
})

const TomLeaseInfo.free(String resource)
```

`lease` is required despite being nullable: "never held" has its own
constructor, `TomLeaseInfo.free`, so a null lease should be stated rather than
arrived at by leaving the argument out.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `resource` | `String` | The inspected resource. |
| `lease` | `TomLease?` | The most recent lease, held or not. |
| `isHeld` | `bool` | Whether a live lease exists now. |
| `wasReleased` | `bool` | Whether the last lease ended by an explicit release. |
| `holderVanished` | `bool` | A lease exists, is no longer held, and was never released — i.e. the holder died (getter). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `describe` | `String describe()` | A readable summary. |
| `toString` | `String toString()` | *(override)* Delegates to `describe`. |

### TomLeaseLock

The mutual-exclusion contract.

- **Extends:** none (abstract class)

#### Constructors

```dart
const TomLeaseLock()
```

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `acquire` | `Future<TomLease?> acquire(String resource, String owner, Duration ttl)` | Grants a lease, or returns `null` if a live one is held elsewhere. |
| `renew` | `Future<TomLease?> renew(TomLease lease, Duration ttl)` | Extends a still-valid lease; `null` when the lease is no longer ours. |
| `release` | `Future<void> release(TomLease lease)` | Gives the lease up early. |
| `inspect` | `Future<TomLeaseInfo> inspect(String resource)` | Reports the resource's state without acquiring. |
| `forget` | `Future<void> forget(TomOneShotResource resource)` | Drops all record of the resource, fencing token included. Takes a `TomOneShotResource`, not a `String`, because forgetting a name that recurs restarts its fencing chain at 1 — see below. |
| `close` | `void close()` | Releases lock-owned resources; a no-op by default. |

### TomOneShotResource

A lease resource name that will never be acquired again once its work is done —
the only kind `TomLeaseLock.forget` accepts.

- **Kind:** extension type over `String`, implementing `String` — every other
  lock method takes it unchanged, but a plain `String` does not convert to it.

Forgetting erases a resource's fencing-token chain, so the next acquisition
starts at token 1. For a name never taken again that costs nothing and saves a
dead record; for a recurring one — a job's `job:<name>` — it restarts the chain,
and a repeated token is not a fencing token. Both kinds of name are resource
strings that differ by a prefix, so the distinction is carried by this type: a
name reaches `forget` only after being declared one-shot where it was built.

| Constructor | Description |
| --- | --- |
| `TomOneShotResource.run(String runId)` | `run:<runId>` — the per-run resource the scheduler leases for a job that allows overlap. Run ids are unique for the life of the queue. |
| `TomOneShotResource.unique(String name)` | Any name the caller guarantees will never be acquired again after it is forgotten; the claim is made, visibly, at this one call. |

### TomMemoryLeaseLock

An in-process lock. Correct within one isolate; it excludes nothing across
processes, which is exactly what a single-node deployment needs and no more.

- **Extends:** `TomLeaseLock`

#### Constructors

```dart
TomMemoryLeaseLock({DateTime Function()? clock})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `clock` | `DateTime Function()` | Time source; injectable so expiry is testable without waiting. |

### TomFileLeaseLock

A cross-process lock built on exclusive file creation in a shared directory, with
the fencing token in the file name. Suitable for several processes on one host or
a shared filesystem.

- **Extends:** `TomLeaseLock`

#### Constructors

```dart
TomFileLeaseLock(String path, {DateTime Function()? clock})
```

Creates the directory if it is missing.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `directory` | `Directory` | Where lease records live. |
| `clock` | `DateTime Function()` | Time source. |

## The scheduler

### TomScheduler

Composes schedule, store, lock and dispatcher into a tick loop.

- **Implements:** `TomClosable`

#### Constructors

```dart
TomScheduler({
  required TomJobStore store,
  required TomJobDispatcher dispatcher,
  Duration tickInterval = const Duration(seconds: 30),
  Duration leaseTimeout = const Duration(minutes: 15),
  String? ownerId,
  DateTime Function()? clock,
  TomJobAlertSink? onAlert,
  Random? random,
  int maxRunsPerTick = 16,
  int maxCatchUpPerTick = 20,
  double tickJitter = 0.1,
  TomLeaseLock? lock,
  Duration leaseTtl = const Duration(minutes: 1),
  Duration? leaseRenewInterval,
})
```

`ownerId` defaults to the construction time plus a random suffix, unique per
scheduler (two of one process included), `clock` to `DateTime.now`,
`onAlert` to a sink that logs at a severity matching the alert kind, and
`leaseRenewInterval` to a third of `leaseTtl`.

Every argument whose range matters is checked at construction, each throwing a
`TomScheduleException` under its own `schedule.scheduler.*` code:

| Condition | Code | Why it is an error |
| --- | --- | --- |
| `tickInterval <= 0` | `tick_interval` | The timer chain re-arms on the next event-loop turn and spins against the store. Use `tick()` to drive passes by hand. |
| `leaseTimeout <= 0` | `lease_timeout` | Every run is abandoned the moment it is claimed, so nothing finishes. |
| `leaseTtl <= 0` | `lease_ttl` | A coordination lease expires as soon as it is acquired. |
| `leaseRenewInterval >= leaseTtl` | `renew_interval` | The lease lapses before its first renewal. |
| `leaseTimeout <= leaseRenewInterval` | `lease_timeout_renewal` | A running attempt is declared abandoned between two renewals of its claim, and handed to a second attempt while the first still works. |
| `maxRunsPerTick < 1` | `runs_per_tick` | No pass claims anything while planning keeps filling the queue. |
| `maxCatchUpPerTick < 1` | `catch_up_per_tick` | Catch-up never progresses. |
| `tickJitter` outside `[0, 1)` | `tick_jitter` | At 1 a tick could be scheduled for immediately. |

`leaseTtl` is checked before `leaseRenewInterval` so that a non-positive TTL is
reported as itself rather than as the renew-interval fault it also causes when
the interval is defaulted from it.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `maxCatchUpScan` | `int` | Hard ceiling (`100000`) on windows examined in one catch-up scan. |
| `tenantGate` | `bool Function(String tenant)?` | Whether a tenant's runs may be claimed now, for every scheduler of the isolate; `null` (the default) claims every tenant's runs. `tom_core_server`'s tenancy installs it so a suspended tenant's runs stay pending until it is resumed. A run of no tenant is never held. |
| `tenantsFor` | `Iterable<String> Function(List<String> types)?` | The active tenants of the given types (every type for an empty list), for every scheduler of the isolate; what a job declaring `TomJobDefinition.tenants` is planned for. `null` (the default) without tenancy: such a job is planned once, outside any tenant. `tom_core_server`'s tenancy installs it. |
| `started` | `Set<TomScheduler>` | The schedulers of this isolate that were started and not yet closed, as an unmodifiable snapshot (getter). `start` adds a scheduler, `close` removes it; `stop` leaves it listed. A graceful shutdown walks it: `stop` every one, `drain` them within its deadline, then `close` them so their leases go back to the cluster at once — `TomServer.shutdown` in `tom_core_server` does exactly that. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `store` | `TomJobStore` | Where runs live. |
| `dispatcher` | `TomJobDispatcher` | How commands are executed. |
| `tickInterval` | `Duration` | Nominal gap between passes. Positive. |
| `leaseTimeout` | `Duration` | After which an **unrenewed** claim counts as abandoned. A running attempt renews its claim every `leaseRenewInterval`, with or without a lock, so this is how long a dead node's run waits to be recovered — independent of any job's `timeout`. Positive, and above `leaseRenewInterval`. |
| `ownerId` | `String` | This scheduler's identity in the store and the lock. |
| `clock` | `DateTime Function()` | Time source; `TomClock.current` (`tomNow`) unless one is passed, read anew each time. |
| `onAlert` | `TomJobAlertSink` | Where alerts go. |
| `random` | `Random` | Jitter source. |
| `maxRunsPerTick` | `int` | Cap on runs dispatched per pass. At least 1. |
| `maxCatchUpPerTick` | `int` | Cap on catch-up windows enqueued per pass. At least 1. |
| `tickJitter` | `double` | Fraction each interval is randomly shortened by, so a cluster started together does not stay in lockstep. |
| `lock` | `TomLeaseLock?` | Cluster coordination; `null` for a single node. |
| `leaseTtl` | `Duration` | Lease lifetime. |
| `leaseRenewInterval` | `Duration` | Heartbeat period while work runs. |
| `jobs` | `Map<String, TomJobDefinition>` | Registered jobs, unmodifiable (getter). |
| `isRunning` | `bool` | Whether the periodic timer is armed (getter). |
| `inFlightCount` | `int` | Runs currently executing (getter). |
| `overrunningCount` | `int` | Bodies still executing after their attempt timed out (getter). Each holds its job — or, with `allowOverlap`, its own run — until it settles; a count that does not fall is a body that never returns. Not included in `inFlightCount`. |
| `heldLeases` | `Map<String, TomLease>` | Leases this scheduler holds, unmodifiable (getter). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `register` | `void register(TomJobDefinition job)` | Adds a job; subscribes its stream for an event schedule. |
| `pauseJob` | `Future<void> pauseJob(String name)` | Pauses the job across every node sharing the store. A paused clock-driven job is not planned, so on resume its missed windows follow its `TomMissedWindowPolicy`; a paused event job's events are enqueued and wait. |
| `resumeJob` | `Future<void> resumeJob(String name)` | Ends the pause; its due runs are claimed from the next pass on. |
| `pausedJobs` | `Future<Map<String, DateTime>> pausedJobs()` | The paused jobs and when each was paused. |
| `deregister` | `void deregister(String name)` | Removes a job and cancels any subscription. |
| `start` | `Future<void> start()` | Adds the scheduler to `started`, then runs one `tick` immediately — which is what recovers abandoned leases and catches up on restart — then repeats roughly every `tickInterval`. Registers the `tom_job_backlog` and `tom_job_backlog_age_seconds` observations on `TomMetrics.registry` (once per scheduler). |
| `stop` | `void stop()` | Stops the timer; in-flight runs are left to finish. The scheduler stays in `started`. |
| `close` | `Future<void> close()` | *(override)* Shutdown: removes the scheduler from `started`, stops, cancels subscriptions, closes the dispatcher, and releases held leases so peers can take the work at once instead of waiting out `leaseTtl`; completes once the releases have landed. A release that fails is logged and left to expire. Cancels the backlog observations `start` registered. |
| `tick` | `Future<void> tick()` | One complete pass — recover, plan, claim, dispatch. Safe to call directly (this is what tests drive); overlapping calls are collapsed rather than re-entered. Awaiting it awaits the pass, not the runs it started — for that, follow with `drain`. |
| `drain` | `Future<void> drain()` | Completes once every run in flight has finished and written its outcome to the store — success, scheduled retry, or terminal failure. The affordance a test asserting an effect, or a shutdown emptying its queue, needs; `stop()` then `await drain()` quiesces the scheduler. A body that outlived its timeout is not waited for — its attempt finished at the timeout, and it may never settle — see `overrunningCount`. |
| `runDue` | `Future<List<TomJobRun>> runDue()` | Plans and dispatches every job due up to the clock's time (read once) and returns when they have run: each run dispatched, as the store records it after its attempt (`state`, `attempt`, `lastError`). Repeats pass and drain until a pass dispatches nothing more; waits for a pass the timer is running. The call a test installation makes after moving its clock. On several nodes over one store and lock each run executes once. |

#### Metrics

The scheduler records into `TomMetrics.registry` (see
[`api_summary_metrics.md`](api_summary_metrics.md)). Every series is labelled
`job` with the job's name — a bounded label, since jobs are registered, not
created per request.

| Series | Kind | Labels | Recorded |
| --- | --- | --- | --- |
| `tom_job_start_lag_seconds` | histogram (`tomLagBuckets`) | `job` | When an attempt is marked started: how long after the run's `runAt` it began. |
| `tom_job_run_duration_seconds` | histogram (`tomLagBuckets`) | `job` | When an attempt ends — succeeded, failed or timed out — if its body was dispatched. A run that never reached dispatch records nothing. |
| `tom_job_runs` | counter (`tom_job_runs_total`) | `job`, `outcome` | When an attempt's outcome is recorded: `succeeded`, `retried` (failed with another attempt scheduled) or `failed` (terminal). |
| `tom_job_last_success_timestamp_seconds` | observed gauge | `job` | At every scrape: the completion time of the job's last success on any node (`TomJobRunHistory.lastSuccess(anyTenant: true)`), in seconds since the epoch; absent until one has. |
| `tom_job_backlog` | observed gauge | `job` | At every snapshot, between `start` and `close`: `store.backlog(clock()).due`, for this scheduler's registered jobs only. |
| `tom_job_backlog_age_seconds` | observed gauge | `job` | At every snapshot, between `start` and `close`: how long the oldest unclaimed due run has been due. |

The backlog gauges are filtered to the jobs registered on this scheduler so two
schedulers sharing a store — an application's and the messaging outbox's
(`messaging.outbox` in `tom_core_server`) — do not both report every job.

## Enums

### TomMissedWindowPolicy

What to do about windows that elapsed while nothing was running.

| Value | Meaning |
| --- | --- |
| `skip` | Forget them; only future windows run. |
| `runOnce` | Collapse them into a single catch-up run (the default). |
| `runAll` | Enqueue every missed window, up to `catchUpLimit`. |

### TomJobRunState

| Value | Meaning |
| --- | --- |
| `pending` | Planned, not yet claimed or awaiting a retry backoff. |
| `running` | Claimed and executing. |
| `succeeded` | Terminal success. |
| `failed` | Terminal failure. |

### TomCalendarRule

| Value | Meaning |
| --- | --- |
| `dayOfMonth` | Fire on a numbered day, counting from the start or the end of the month. |
| `weekdayOfMonth` | Fire on the *n*-th (or last) given weekday of the month. |

### TomJobAlertKind

| Value | Meaning |
| --- | --- |
| `attemptFailed` | An attempt failed and another will follow. |
| `timedOut` | An attempt exceeded the job's `timeout`. Its body is still running and holds the job until it settles. |
| `runFailed` | Every attempt is spent; the run is terminally failed. |
| `runAbandoned` | A run whose lease expired was returned to the queue — it *will* run again. |
| `recoveryDeclined` | A run interrupted mid-execution was **not** re-queued, because its job does not set `requestsRecovery`. It will *not* run again; if that work mattered, a human has to decide what to do. |
| `windowsMissed` | Windows were skipped by the missed-window policy. |
| `neverFires` | A registered job's schedule will never produce a window — an unmatched recurrence, or a `TomOnceSchedule` whose instant had already passed. Raised once per job per scheduler, not once per tick. |
| `lockContended` | A cluster peer held the lease, so this node did not run the work. Routine in a healthy cluster (logged at debug), but it is what distinguishes "every node is conceding" from "nobody scheduled it". |
| `leaseStolen` | This node took over a lease whose holder had let it expire. |
| `leaseLost` | A lease could not be renewed while its work was still running — another node may already be executing it, and the work in flight here cannot be recalled. The window in which at-least-once becomes visible. |

## Exceptions and mixins

| Type | Kind | Description |
| --- | --- | --- |
| `TomScheduleException` | class | Schedule/definition/scheduler misconfiguration (extends `TomException`). Thrown eagerly at construction, never at tick time. |
| `TomScheduledJobException` | class | Annotation-scan failure — a job with no trigger, two triggers, a duplicate name (extends `TomException`). |
| `TomPermanentFailure` | mixin | Marker meaning "do not retry"; mix into an application exception to opt out of the retry policy. |

## Global Functions and Constants

| Name | Kind | Description |
| --- | --- | --- |
| `TomJobAlertSink` | typedef | `void Function(TomJobAlert alert)` — where the scheduler reports. |
| `tomCompareSuccesses` | function | `int tomCompareSuccesses(TomJobRun a, TomJobRun b)` — the order of `lastSuccess`: the later `completedAt`, then the later `scheduledFor`, then the greater `id`; runs completed in one instant are not equal. |
