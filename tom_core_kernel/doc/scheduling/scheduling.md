# Scheduling Module

The Scheduling module runs work on a schedule and keeps a durable record of every
occurrence. It answers three questions that an in-process `Timer` cannot: *what
should have run while the process was down*, *what happens when an attempt
fails*, and *which node in a cluster actually runs a given occurrence*.

## Table of Contents

- [Overview](#overview)
- [Quick Start](#quick-start)
  - [Runnable examples](#runnable-examples)
- [The Execution Guarantee](#the-execution-guarantee)
  - [What "idempotent" means here](#what-idempotent-means-here)
  - [Where the duplicate comes from](#where-the-duplicate-comes-from)
- [Schedules](#schedules)
- [Declaring a Job](#declaring-a-job)
  - [Declaring the Trigger](#declaring-the-trigger)
  - [Calendar Expressions](#calendar-expressions)
  - [The Name Is the Store Key](#the-name-is-the-store-key)
  - [Reaching Collaborators](#reaching-collaborators)
  - [Event Jobs](#event-jobs)
  - [What the Scan Checks](#what-the-scan-checks)
- [Job Definitions](#job-definitions)
- [The Job Store](#the-job-store)
  - [Runs under an id of their own](#runs-under-an-id-of-their-own)
  - [The on-disk format](#the-on-disk-format)
  - [Shared by several processes](#shared-by-several-processes)
  - [When the file is damaged](#when-the-file-is-damaged)
- [The Scheduler](#the-scheduler)
- [Missed Windows](#missed-windows)
- [Recovering an Interrupted Run](#recovering-an-interrupted-run)
  - [And what the losing node must not do](#and-what-the-losing-node-must-not-do)
- [Retries, Backoff and Timeouts](#retries-backoff-and-timeouts)
- [Priority](#priority)
- [Pausing a Job](#pausing-a-job)
- [Checkpoints](#checkpoints)
  - [Where a save goes](#where-a-save-goes)
- [Running More Than One Node](#running-more-than-one-node)
  - [What the lease is taken on](#what-the-lease-is-taken-on)
- [Runs and Tenants](#runs-and-tenants)
  - [A job planned per tenant](#a-job-planned-per-tenant)
- [Lease Locks](#lease-locks)
  - [Choosing a substrate](#choosing-a-substrate)
- [Observability](#observability)
  - [The ids a run logs under](#the-ids-a-run-logs-under)
  - [Metrics](#metrics)
- [Best Practices](#best-practices)
- [Dependencies](#dependencies)

---

## Overview

| Type | Kind | Purpose |
| --- | --- | --- |
| `TomSchedule` | abstract class | The "when" contract — `nextFireAfter` and nothing about jobs. |
| `TomCronSchedule` | class | A standard five-field POSIX cron expression. |
| `TomCalendarSchedule` | class | Recurrences that cron cannot express. |
| `TomIntervalSchedule` | class | A fixed period measured from an anchor instant. |
| `TomOnceSchedule` | class | A single absolute instant: fire once at `at`, then never again. |
| `TomEventSchedule` | class | A trigger fed by a source rather than a clock. |
| `TomCalendarRule` | enum | `dayOfMonth`, `weekdayOfMonth`. |
| `TomJobDefinition` | class | A named schedule bound to a `TomCommand` factory, plus retry/timeout/overlap/catch-up policy. |
| `TomJobTenants` | class | The tenants a clock-driven job is planned for, once each — a [job planned per tenant](#a-job-planned-per-tenant). |
| `TomRetryPolicy` | class | Exponential backoff with jitter (`none` for no retry). |
| `TomMissedWindowPolicy` | enum | `skip`, `runOnce`, `runAll`. |
| `TomJobDispatcher` | abstract class | How a job's command is executed. |
| `TomWorkerPoolJobDispatcher` | class | Runs job bodies on an existing `TomWorkerPool`. |
| `TomInlineJobDispatcher` | class | Runs job bodies in the calling isolate. |
| `TomJobAlert` | class | Everything the scheduler wants an operator to know. |
| `TomJobAlertKind` | enum | Attempt/run failures, timeouts, missed windows, never-fires, and the four lease outcomes. |
| `TomJobAlertSink` | typedef | `void Function(TomJobAlert alert)`. |
| `TomPermanentFailure` | mixin | Marker meaning "do not retry". |
| `TomPermanentJobFailure` | class | The ready-made permanent failure. |
| `TomJobBase` | abstract class | Base for an annotation-declared job; carries the injected `TomJobRun`. |
| `TomScheduledJob` | class | The `@TomScheduledJob` annotation — exactly one of `cron`/`interval`/`calendar`/`event`. |
| `TomScheduledJobs` | class | Reflection-driven `discover` / `registerAll`. |
| `TomJobRun` | class | One row per schedule *window* — the idempotence key across restarts and cluster nodes. |
| `TomJobRunState` | enum | `pending`, `running`, `succeeded`, `failed`. |
| `TomJobStore` | abstract class | The persistence contract the tick loop is written in. |
| `TomJobRunHistory` | abstract interface class | A store's run history beside `TomJobStore`: `lastSuccess`, which the memory, file and SQL stores answer. |
| `TomJobStoreHistory` | extension | `lastSuccess` on any `TomJobStore`; `null` for a store that keeps no history. |
| `TomMemoryJobStore` | class | A `TomJobStore` that keeps everything in memory and nothing across restarts. |
| `TomFileJobStore` | class | A `TomJobStore` that mirrors the queue to a JSON file on every mutation. Exported by `tom_core_kernel_io.dart` (`dart:io`). |
| `TomJobBacklog` | class | One job's due, unclaimed runs — how many, and since when the oldest has been due — as `TomJobStore.backlog` answers them. |
| `TomLease` | class | A time-limited claim carrying a monotonic fencing `token`. |
| `TomLeaseInfo` | class | A resource's lock state, including "the holder vanished". |
| `TomLeaseLock` | abstract class | The mutual-exclusion contract. |
| `TomMemoryLeaseLock` | class | A `TomLeaseLock` confined to one process. |
| `TomFileLeaseLock` | class | A `TomLeaseLock` that coordinates **separate processes** through a shared directory. Exported by `tom_core_kernel_io.dart` (`dart:io`). |
| `TomScheduler` | class | The tick loop: recover, plan, claim, lease, dispatch, retry (implements `TomClosable`). |
| `TomScheduleException` | class | Thrown when a schedule expression cannot be parsed or is self-contradictory. |
| `TomScheduledJobException` | class | Raised when an annotated job cannot be turned into a `TomJobDefinition`. |
| `TomJobClaim` | class | A ticket proving that one particular claim of `run` was won. |
| `TomJobRunContext` | class | What a running body may ask of its run: its id and job, the checkpoint it starts from, and `saveCheckpoint`. |
| `TomJobRunCommand` | class | The command the scheduler dispatches around every body: runs each attempt under a request id of its own inside its `TomJobRunContext`, and carries the port a save travels back through. |
| `TomOneShotResource` | extension type | A lease resource name that will never be acquired again once its work is done — the only kind `TomLeaseLock.forget` accepts. |

A **job** pairs a [schedule](#schedules) with a body. The **scheduler** turns the
schedule into a stream of **windows** — the instants the job was supposed to fire
— and records each one in a **store** as a `TomJobRun`. A run is claimed,
dispatched, and completed or retried; the store is what makes all of that survive
a restart.

## Quick Start

Write the job as a class and say when it runs:

```dart
import 'package:tom_core_kernel/tom_core_kernel.dart';

@tomReflector
@TomScheduledJob(
  cron: '0 3 * * *',
  retry: TomRetryPolicy(maxAttempts: 5),
  timeout: Duration(minutes: 30),
)
class NightlyReport extends TomJobBase {
  @override
  Future<Object?> execute() async => buildReportFor(run.scheduledFor);

  // Your own work — not framework API.
  Future<Object?> buildReportFor(DateTime scheduledFor) async => null;
}
```

Start-up then has nothing job-specific in it:

```dart
final scheduler = TomScheduler(
  store: TomFileJobStore('var/jobs.json'),
  dispatcher: const TomInlineJobDispatcher(),
  ownerId: 'api-1',
);

TomScheduledJobs.registerAll(scheduler);
await scheduler.start();
```

The body knows the `TomJobRun` it is executing, so it can work on
`run.scheduledFor` — the window — rather than on "now". That distinction is what
makes a catch-up run produce the report for the day it *missed* rather than for
the day it happens to run.

See [Declaring a Job](#declaring-a-job) for the full annotation, and
[Job Definitions](#job-definitions) for the hand-written form, which stays
available for the jobs an annotation cannot express.

### Runnable examples

Everything in this guide is demonstrated, and asserted, in
[`example/samples/scheduling/`](../../example/samples/scheduling/). It needs no
database and no containers: an in-memory store, an in-memory lease lock and a
clock the examples move by hand, so every outcome is an equality rather than a
timing.

| File | What it shows |
| --- | --- |
| [`01_memory_substrate_example.dart`](../../example/samples/scheduling/01_memory_substrate_example.dart) | One window from registration to a completed row; what a `TomJobRun` records; what the lease is taken on |
| [`02_declared_job_example.dart`](../../example/samples/scheduling/02_declared_job_example.dart) | `@TomScheduledJob` discovery, a malformed declaration failing the scan by name, and declared jobs coexisting with hand-written ones |
| [`03_schedule_kinds_example.dart`](../../example/samples/scheduling/03_schedule_kinds_example.dart) | What each schedule kind answers, an event job in motion, and every missed-window policy across one outage — including a one-shot deadline that survives it |
| [`04_execution_guarantee_example.dart`](../../example/samples/scheduling/04_execution_guarantee_example.dart) | The duplicate a retry produces, the two abandonment cases, a fencing token making a displaced node harmless, and a body that outlives its timeout holding its job until it settles |
| [`05_durable_store_example.dart`](../../example/samples/scheduling/05_durable_store_example.dart) | `TomFileJobStore` and `TomFileLeaseLock` across a restart: a planned window, an in-flight run and a lease outliving their process, and two stores over one file sharing one queue |
| [`06_priority_pause_checkpoint_example.dart`](../../example/samples/scheduling/06_priority_pause_checkpoint_example.dart) | The most urgent due run claimed first, a paused job's queued run waiting and running after the resume, and a retried attempt starting from the checkpoint the failed one saved |

```bash
dart run --enable-asserts example/samples/scheduling/00_run_all_examples.dart
```

## The Execution Guarantee

**Read this before writing a job body.**

> **A job body may run more than once for the same window. It will not silently
> run zero times. Write bodies to be idempotent.**

That is *at-least-once*, and it is a deliberate choice rather than a limitation
that was left unfixed. At-most-once and at-least-once are the only two options,
and they fail in opposite directions:

- **At-most-once** would mean marking a run complete *before* executing it. A
  node that dies mid-run then leaves work that was silently never done — the
  nightly invoice run that produced no invoices and told nobody.
- **At-least-once** means marking a run complete *after* executing it. A node
  that dies mid-run leaves a run that another node will pick up, so the work
  happens — possibly twice.

For scheduled business work, silent omission is the worse failure, so the module
takes at-least-once and gives you the tools to make duplication harmless.

### What "idempotent" means here

Being idempotent is not usually hard, and `run.scheduledFor` is the key: it is
stable across every attempt and every node, which makes it a natural idempotence
key.

```dart
// Good: keyed on the window, so a second execution is a no-op.
await reports.upsert(key: run.scheduledFor, body: buildReport());

// Bad: appends unconditionally, so a retry duplicates the row.
await reports.insert(body: buildReport());
```

If the effect genuinely cannot be made idempotent — sending an email, charging a
card — record the effect against `run.scheduledFor` transactionally with
performing it, and check that record first.

### Where the duplicate comes from

With a `TomLeaseLock` configured, only one node holds a window at a time under
normal operation. A duplicate needs a node to be **paused longer than its lease
TTL** — a stop-the-world pause, a suspended VM, a wedged disk — so that its lease
lapses, a peer takes over, and the original then wakes up and finishes. The
scheduler detects this on its next heartbeat and stops the displaced node from
*recording* an outcome (see [`leaseLost`](#observability)), but by then the work
itself may already have happened twice.

Closing that last gap requires the protected resource to check the **fencing
token** — see [Lease Locks](#lease-locks). Against a token-checking resource the
effect is single-fire even under a pause. Against everything else, idempotence is
the contract.

The other source is a **timeout**. A `timeout` fails the *attempt*; it cannot
stop the *body*, because Dart cannot cancel arbitrary asynchronous work, so the
body goes on running after its attempt was failed and its retry made due. The
scheduler does not start that retry beside it: until the body settles, the job
stays held — on this node through its busy mark, across the cluster through its
lease, which the heartbeat keeps renewing — and `overrunningCount` counts it
(with `allowOverlap: true` only the timed-out window is held, not the job). So a
timeout never puts two bodies in flight for one window. What it does leave is a
**sequential** duplicate: the late body completed its work, discarded as an
outcome but not undone, and the retry then does the work again. That is the
same duplicate a retry always is, and the same window key absorbs it — see
example 5 of `04_execution_guarantee_example.dart`.

A body that never settles holds its job — or, with overlap allowed, its window —
indefinitely: nothing behind it starts, and a `timedOut` alert followed by an
`overrunningCount` that does not fall is the signal. A body that can hang should
carry a deadline of its own, shorter than the job's `timeout`, so that it
returns and releases the job.

## Schedules

A `TomSchedule` answers one question: `nextFireAfter(instant)`. Five
implementations ship, one of them with two constructors:

| Schedule | Fires |
| --- | --- |
| `TomCronSchedule('0 3 * * *')` | Standard five-field cron, with `@daily`-style macros |
| `TomCalendarSchedule.dayOfMonth(...)` | Calendar rules: the 15th, the last day, every quarter |
| `TomCalendarSchedule.weekdayOfMonth(...)` | The second Tuesday, the last Friday |
| `TomIntervalSchedule(Duration(minutes: 5))` | A fixed grid anchored at an instant |
| `TomOnceSchedule(DateTime.utc(2026, 8, 1, 9))` | Exactly once, at one absolute instant, then never again |
| `TomEventSchedule(stream)` | Not clock-driven at all — a stream enqueues the runs |

Each constructor checks its arguments and throws a `TomScheduleException` for a
schedule that could never fire as written:

| Key | Raised when |
| --- | --- |
| `schedule.cron.empty` | the cron expression is empty |
| `schedule.cron.field_count` | it does not have exactly five fields (after macro expansion) |
| `schedule.cron.invalid_field` | a field does not parse — a bad number, range or step, or a value out of the field's range |
| `schedule.calendar.day_of_month` | `dayOfMonth` is not `1..31` or `-1..-31` |
| `schedule.calendar.weekday` | `weekday` is not `DateTime.monday..DateTime.sunday` |
| `schedule.calendar.ordinal` | `ordinal` is not `1..5`, or `-1` for the last occurrence |
| `schedule.calendar.month_interval` | `monthInterval` is not `1..12` |
| `schedule.calendar.anchor_month` | `anchorMonth` is not `1..12` |
| `schedule.calendar.hour` | `hour` is not `0..23` |
| `schedule.calendar.minute` | `minute` is not `0..59` |
| `schedule.interval.period` | the interval's period is not positive |

Three behaviours worth knowing:

- **Cron day fields are OR-ed**, per POSIX: with both day-of-month and
  day-of-week restricted, a day matching *either* fires. A step counts as a
  restriction — `*/2` names half the days — so `0 0 */2 * *` is odd days, and
  `0 0 */2 * MON` is odd days *or* Mondays. Only a bare `*`, or the equivalent
  `*/1`, leaves a day field unrestricted. Vixie cron differs here, reading
  every `*/n` as unrestricted and ANDing instead.
- **Intervals do not drift.** The grid is absolute, so a scheduler that was down
  for an hour resumes on the original grid rather than restarting from the
  moment it woke up.
- **A one-shot names an instant, not a wall-clock position.** The recurring
  schedules take their meaning from the zone of the instant they are asked
  about — "03:00" is 03:00 wherever you stand. `TomOnceSchedule` is the
  exception: it already knows the exact point in time, so the zone only decides
  how the answer is *rendered*, never which moment it means. Pass a local
  `DateTime` and you get that machine's reading of it; the schedule fires at the
  same absolute instant either way.
- **Across a DST boundary, cron and intervals move opposite ways.** Cron and
  calendar hold the wall clock, so a local `0 3 * * *` stays at 03:00 and the gap
  to the previous run becomes 23 or 25 hours. An interval holds the grid, so a
  24-hour period stays 24 real hours and its wall-clock time shifts by an hour.
  Pick by what the job actually needs — local 03:00 for a nightly report, 24 real
  hours for a token refresh — and ask in UTC when it must ignore civil time
  altogether.

`TomEventSchedule` inverts the direction: instead of the clock producing windows,
each event on the stream enqueues a run carrying its payload. Two events at the
same instant collapse into one run, since the window *is* the instant.

The payload is **stored**, not merely handed along, so it has to be
JSON-encodable: maps, lists, strings, numbers, booleans, `null`, and objects
with a `toJson()`. `enqueue` checks it and refuses what it could not write,
throwing a `schedule.job.payload` `TomScheduleException` naming the job and the
offending type — and refusing *before* the queue changes, because a run accepted
into memory and then found unwritable would be re-encoded by every later mirror,
quietly stopping the whole queue from reaching disk again. The in-memory store
applies the same check even though it has nothing to write: the restriction is
the contract's, and a payload only memory would accept is one that fails the
first time the application is deployed against a database. A `DateTime` is the
usual casualty — send `toIso8601String()` instead.

An event's enqueue is deliberately not awaited, so that a slow store cannot
stall the event source. A refusal therefore arrives as a `runFailed` alert
against the job, not as an exception at the `add()` call.

## Declaring a Job

**This is the recommended way to write a job.** A class annotated with
`@TomScheduledJob` *is* its own registration: there is no second place where the
job's name, schedule and policies are repeated, and therefore no way for the two
to drift apart. A job class cannot exist and be unregistered; a registration
cannot out-live the class it names; and a rename is just a rename.

```dart
@tomReflector
@TomScheduledJob(cron: '0 3 * * *')
class NightlyReconciliation extends TomJobBase {
  @override
  Future<Object?> execute() async => reconcile(run.scheduledFor);

  // Your own work — not framework API.
  Future<Object?> reconcile(DateTime scheduledFor) async => null;
}
```

`@tomReflector` is not optional. The reflection substrate exposes only
"every annotated class", with no by-annotation and no by-supertype query, so a
job that is not in the application's reflection build is not discoverable at
all.

### Declaring the Trigger

A `TomSchedule` is not a constant and so cannot be an annotation argument. The
trigger is declared instead by four **mutually exclusive** fields, of which
**exactly one** must be set:

| Field | Builds | Example |
| --- | --- | --- |
| `cron:` | `TomCronSchedule` | `cron: '0 3 * * *'`, `cron: '@daily'` |
| `interval:` | `TomIntervalSchedule` | `interval: Duration(minutes: 15)` |
| `calendar:` | `TomCalendarSchedule` | `calendar: 'day:-1 at:23:30'` |
| `event: true` | `TomEventSchedule` | see [Event Jobs](#event-jobs) |

The remaining fields map one-to-one onto `TomJobDefinition`: `retry`, `timeout`,
`missedWindow`, `catchUpLimit`, `allowOverlap`, `requestsRecovery` and
`priority`, with the same defaults. `requestsRecovery` is the one to think about deliberately — see
[Recovering an Interrupted Run](#recovering-an-interrupted-run).

`TomOnceSchedule` has no annotation field on purpose — a one-shot's instant is a
`DateTime`, which is not a constant either, and a "fire in three days" that
recomputed itself on every restart would never fire. Use a
[hand-written definition](#job-definitions) for that.

### Calendar Expressions

`calendar:` is a string because the calendar rules — the month-relative ones
cron cannot spell — need several values, and an annotation reads better with one
field than with seven. Terms are whitespace-separated `key:value` pairs:

| Term | Meaning | Default |
| --- | --- | --- |
| `day:<n>` | day of month, `1`..`31`, or `-1`..`-31` counting from the month's end | — |
| `weekday:<ordinal>/<day>` | ordinal `1`..`5` or `last`; day `mon`..`sun` | — |
| `at:<HH:MM>` | time of day | `00:00` |
| `every:<months>` | month interval, `1`..`12` | `1` |
| `from:<month>` | the month `1`..`12` the interval is anchored on | `1` |

Exactly one of `day:` and `weekday:` selects the rule.

```dart
@tomReflector
@TomScheduledJob(calendar: 'day:-1 at:23:30')        // month end, 23:30
class MonthEndCloseJob extends TomJobBase { /* … */ }

@tomReflector
@TomScheduledJob(calendar: 'weekday:2/tue at:09:00 every:3 from:2')
class QuarterlyReviewJob extends TomJobBase { /* … */ }
```

Parsing is strict: an unknown term, a repeated term or a malformed value is
rejected at scan rather than ignored, because a silently dropped `at:` would
move a month-end job to midnight and nothing would say so.

### The Name Is the Store Key

`name:` defaults to the class's simple name and stays overridable, and the
reason matters.

The name is what a `TomJobStore` keys runs by. Renaming the class of a job that
already has stored runs therefore **orphans its history**: the old rows stay
under the old name, and the job re-anchors as if it had never run — which, with
`TomMissedWindowPolicy.runAll`, can mean a burst of catch-up work nobody asked
for. Pin the old name when renaming a job that is already in production:

```dart
@TomScheduledJob(name: 'legacy-cleanup', interval: Duration(minutes: 15))
class ExpiredSessionCleanup extends TomJobBase { ... }
```

### Reaching Collaborators

A job body is instantiated per run by reflection, through the class's
**no-argument constructor**. There is no call site to pass collaborators from,
so resolve them — from the bean locator, in the constructor or in `execute`:

```dart
@tomReflector
@TomScheduledJob(cron: '@daily')
class ExpireSessions extends TomJobBase {
  final TomBean<SessionService> _sessions = TomBean<SessionService>();

  @override
  Future<Object?> execute() async =>
      _sessions.get().expireBefore(run.scheduledFor);
}
```

This is not a workaround for the annotation. It is the wiring every other
framework component uses, and it is the only form that survives dispatch to a
worker isolate, where a captured reference would not have.

Extending `TomJobBase` is what gives the body its `run`, and with it the window,
the attempt number and any event payload. A plain `TomCommand` with a
no-argument constructor is accepted too — it simply has no way to ask which
occurrence it is.

### Event Jobs

`event: true` declares the job event-triggered. A `Stream` is not a constant
either, so the source is supplied at scan time, keyed by job name:

```dart
TomScheduledJobs.registerAll(
  scheduler,
  eventSource: (name) => name == 'OnInvoiceIssued' ? invoices.stream : null,
);
```

A job declared `event: true` whose source does not resolve is a **scan failure**,
not a job that quietly never fires.

### What the Scan Checks

This is the point of the whole route, and it is worth being explicit about what
it buys. Quartz stores a job's class as a *string* and resolves it when the
trigger fires: a rename parks the trigger in `ERROR` permanently, and cluster
recovery silently skips a firing whose class no longer resolves. Here the class
is present at compile time, and every other way to get a declaration wrong is
reported **at start-up**, naming the offending class:

| Key | Raised when |
| --- | --- |
| `scheduled_job.unnamed` | the job's name, declared or taken from the class, is blank |
| `scheduled_job.no_schedule` | none of `cron:`/`interval:`/`calendar:`/`event:` is set |
| `scheduled_job.multiple_schedules` | more than one of them is set |
| `scheduled_job.invalid_cron` | the cron expression does not parse |
| `scheduled_job.invalid_calendar` | the calendar expression does not parse, or is out of range |
| `scheduled_job.invalid_interval` | the interval is not positive |
| `scheduled_job.invalid_policy` | `catchUpLimit` or `timeout` is out of range |
| `scheduled_job.not_a_command` | the class is not a `TomCommand` |
| `scheduled_job.not_constructible` | the class has no usable no-argument constructor |
| `scheduled_job.no_event_source` | `event: true` with no resolvable stream |
| `scheduled_job.duplicate_name` | two classes claim one job name |
| `scheduled_job.name_already_registered` | a discovered job would replace one already registered |

`duplicate_name` names **both** declaring classes, not just the second one the
scan reached. The scan aborts, so the message is the only thing the operator
gets, and resolving the clash means deleting or renaming one of *two*
declarations — naming one would leave the other to be found by grepping the
codebase for the job name.

Every declaration is validated before any of them is registered, so a start-up
with one bad job registers *none* of them rather than half of them.

`TomScheduledJobs.discover()` returns the definitions instead of registering
them, and both it and `registerAll` take a `where:` predicate that narrows the
scan — which is how one binary can run different jobs in different deployment
profiles.

## Job Definitions

A `TomJobDefinition` is what [discovery](#declaring-a-job) produces, and writing
one by hand remains fully supported — it is the **escape hatch** for the jobs an
annotation cannot express: a schedule computed from configuration, a body that
must close over something, a `TomOnceSchedule` whose instant was loaded from a
database. Hand-written and discovered jobs coexist in one scheduler.

```dart
TomJobDefinition(
  name: 'reconcile',              // unique; also the lease resource
  schedule: TomIntervalSchedule(const Duration(minutes: 15)),
  body: (run) => ReconcileCommand(run.scheduledFor),
  retryPolicy: const TomRetryPolicy(maxAttempts: 4),
  timeout: const Duration(minutes: 10),
  missedWindowPolicy: TomMissedWindowPolicy.runOnce,
  catchUpLimit: 24,
  allowOverlap: false,
  requestsRecovery: false,        // may a partial execution be re-run?
  priority: 0,                    // higher is claimed first
)
```

The constructor refuses a definition that could not be stored or run: a blank
`name` is `schedule.job.unnamed`, a `catchUpLimit` below 1 is
`schedule.job.catch_up_limit`, and a `timeout` that is not positive is
`schedule.job.timeout`. It also validates the retry policy it adopts — see
[Retries, Backoff and Timeouts](#retries-backoff-and-timeouts).

`body` is a **factory**, not the work itself: it is called once per attempt and
returns a `TomCommand`. That is what lets the same job run on an isolate pool —
the command is the unit that crosses the isolate boundary.

## The Job Store

`TomJobStore` is the durable queue. The unit is the `TomJobRun`:

| Field | Meaning |
| --- | --- |
| `scheduledFor` | The **window** — the instant the job was supposed to fire. Stable across attempts and nodes, so it doubles as the idempotence key of a windowed run |
| `runAt` | When this run should next be *attempted*. Equal to `scheduledFor` for a first attempt, later for a backed-off retry |
| `attempt` | Which attempt is next or in flight, 1-based |
| `state` | `pending`, `running`, `succeeded`, `failed` |
| `claimedBy` / `claimedAt` | The node holding it, and when — the store's own lease |
| `claimToken` | Which claim of this run is current: a counter that rises on every claim and never repeats |
| `startedAt` | When execution actually began, or `null` if it never did |
| `priority` | The job's priority when the run was planned; the claim takes higher first — see [Priority](#priority) |
| `checkpoint` | The progress the body last saved, an opaque JSON map, or `null` — see [Checkpoints](#checkpoints) |
| `windowed` | Whether the run realises a window — one run per job, tenant and `scheduledFor`, found with `findWindow`. `true` (the default) for the runs the scheduler plans; `false` for a run a component enqueues under an id of its own — see [Runs under an id of their own](#runs-under-an-id-of-their-own) |

`startedAt` is not a duplicate of `claimedAt`. A run can be claimed and never
start — the node dies in the gap — and the two cases must be recovered
differently; see [Recovering an Interrupted Run](#recovering-an-interrupted-run).
The scheduler calls `markStarted` immediately before dispatching the body, so the
distinction is recorded where a *peer* can read it rather than being remembered
in the node that is about to disappear.

The store also answers `backlog(now)`: the runs that are due — `pending`, with
`runAt` at or before `now` — and that nobody has claimed, grouped per job as a
`TomJobBacklog` (`due`, `oldestDueAt`). It changes nothing; the scheduler reads
it for its [backlog gauges](#metrics). A paused job's runs are not in it.

`enqueue` adds a run, or replaces the run recorded under its id; the caller is
responsible for idempotence. `findWindow(jobName, scheduledFor, tenant:)`
answers the windowed run of that job, window and tenant, and `lastWindow`
the latest window of a job's windowed runs, whatever their outcome.
`lastSuccess(jobName, tenant:, anyTenant:)` answers the latest run that
succeeded — the job's run history as an operator reads it; of runs completed
in one instant, the later window, then the greater id (`tomCompareSuccesses`,
the order every store uses) — and a purge does
not lose it: the memory and file stores keep the latest purged success of each
job and tenant (the file store writes it with the queue), the SQL store reads
its archive. `findRun(id)` answers the run
recorded under an id, in any state, or `null`. A run `purgeFinished` removed is
not found.

The contract also holds the paused jobs (`pauseJob`, `resumeJob`, `pausedJobs` —
see [Pausing a Job](#pausing-a-job)) and the checkpoint a running body saves
(`saveCheckpoint`, fenced on the claim like every transition — see
[Checkpoints](#checkpoints)). `claimDue` takes due runs by descending
`priority`, in queue order among equals, and passes over the runs of a paused
job.

Two implementations ship here:

- **`TomMemoryJobStore`** — one process, nothing survives a restart. Right for
  tests and for jobs whose loss on restart is acceptable.
- **`TomFileJobStore`** — a JSON file holding the whole queue as **one
  document**, rewritten on every mutation. Survives a restart; an in-flight run comes back
  as an *expired claim* rather than as lost work, so the scheduler recovers it
  on its next tick. Several stores over one file — processes on one host or a
  shared mount, isolates in one process — share **one queue**: every operation
  holds a file mutex, re-reads the file and writes it back, so a run is claimed
  by exactly one of them and what one completes is completed for all. See
  [Shared by several processes](#shared-by-several-processes).

A third, **`TomSqlJobStore`**, ships in `tom_core_server` — the kernel has no
persistence layer, so the relational implementation belongs one layer up. It is
the production choice for a cluster; see
[Choosing a substrate](#choosing-a-substrate).

### Runs under an id of their own

The scheduler's planned runs are windowed: a schedule's windows, and an event's
instant of arrival — which deliberately collapses the events of one instant
into one run. `findWindow` is what makes planning them idempotent.

A component that enqueues runs itself rather than through a schedule — in
`tom_core_server`, the messaging outbox, the bus relay, the saga orchestrator
and the notification digests — enqueues them with `windowed: false` under an id
of its own. Its id is its idempotence key, found with `findRun`: the outbox keys
each run by its message, and a message whose run is already there — queued,
delivered or failed for good — is not queued again. Such a run takes no window:
`findWindow` never answers it and `lastWindow` does not count it, so two such
runs of one job and tenant enqueued in the same instant — on two nodes, say —
are two runs, and neither stands in for the window of that instant.

### The on-disk format

One JSON object with three members: `runs`, an array of run objects, `paused`,
the paused jobs by name with the instant each was paused, and
`purgedSuccesses`, the latest succeeded run of each job and tenant that a purge
removed (what `lastSuccess` answers after it), run objects too. A queue holding a
single pending run of a job that is not paused, pretty-printed (the file itself
is written unindented):

```json
{
  "runs": [
    {
      "id": "nightly-report:1772330400000000:0",
      "jobName": "nightly-report",
      "scheduledFor": "2026-03-01T02:00:00.000Z",
      "runAt": "2026-03-01T02:00:00.000Z",
      "state": "pending",
      "attempt": 1,
      "claimedBy": null,
      "claimedAt": null,
      "claimToken": 0,
      "startedAt": null,
      "lastError": null,
      "completedAt": null,
      "payload": null,
      "tenant": null,
      "priority": 0,
      "checkpoint": null,
      "windowed": true
    }
  ],
  "paused": {},
  "purgedSuccesses": []
}
```

Every field is written, `null` included, rather than omitted when empty — so the
shape on disk is the same for every run and a file can be eyeballed without
cross-referencing which fields a given build chose to skip. Decoding tolerates
more than that: a missing `attempt` reads as `1`, a missing `claimToken` and a
missing `priority` as `0`, a missing `checkpoint` as none, a missing `windowed`
as `true`, a missing `paused` as
no paused jobs, a missing `purgedSuccesses` as none, and an unrecognised `state` reads as `pending`, so a queue written by a newer
build cannot stop an older one from starting.

The `id` is `<jobName>:<microsecondsSinceEpoch>:<counter>`, assigned by the
scheduler as it enqueues the window. Treat it as opaque — it is the store's own
handle for the record. The idempotence key of a windowed run is `scheduledFor`.

**The single document is the whole point of the format, and it is worth being
precise about it**, because the obvious alternative fails differently and a reader who
assumes the wrong one will size the risk wrongly. This is *not* a JSON-lines /
append-per-record log, where a torn last line costs one record and the rest of
the file is still good. It is rewritten in full every time, so there is no such
thing as losing only the last record: either the file parses and the whole queue
is there, or it does not and the loader treats it as empty (deliberately — one
bad byte must not stop a scheduler from starting, since starting is how the rest
of the queue gets drained) — after moving it aside and saying so, which is the
subject of [When the file is damaged](#when-the-file-is-damaged) below.

The whole-file rewrite is the deliberate choice. The queue is small — one record
per schedule window, purged once terminal — so rewriting it costs less than the
compaction bookkeeping an append-only journal would need to stay small.

What makes that safe is that the write is **atomic**: the new content is staged
in a sibling `<queue>.<pid>.tmp` and renamed over the target, a rename being
atomic within a directory. A process killed mid-write — or one that hits a full
disk — therefore leaves the previous queue on disk, not a truncated one. Without
that, the two properties above would compose badly: a torn write would not lose
the run being recorded, it would lose *every* run. The staging file carries the
process id so that two nodes on a shared mount cannot publish each other's
half-written files; a stray one left by a crash is ignored by the loader and
overwritten by that process's next write.

### Shared by several processes

A store's in-memory queue is only a working copy. Each operation — enqueue,
claim, complete, fail, renew, recover, even `all()` and `backlog()` — takes an exclusive mutex,
**re-reads the file**, applies itself, writes the file back if it changed
anything, and releases the mutex. The mutex is a `TomFileLeaseLock` on the
sibling directory `<queue>.lock`, so it holds between processes and between
isolates alike, and a fresh owner per operation makes two concurrent operations
of one store exclude each other too.

Both halves are needed. A store that read the file only at construction and
then mirrored its own copy to it would not share anything: each would work from
a copy the others never see, overwrite their writes wholesale, and run windows
they had already completed.

The mutex is a lease of 30 seconds, so a process that dies while holding it —
inside one operation, which takes milliseconds — blocks its peers for at most
that long before one of them takes it over. A holder *paused* for longer than
that inside an operation could still write a stale queue over a newer one; that
is the hazard every lease carries, here needing a half-minute stall inside a
millisecond operation.

### When the file is damaged

The atomic write stops this process from *producing* a torn file. It can do
nothing about one that is already damaged — written by an older build, mangled
by a failing disk, or hand-edited by someone debugging an incident — so the
loader has to have an answer for finding one.

That answer is never to throw. `TomFileJobStore` is built during startup wiring,
so a constructor that refused a bad byte would turn a past crash into a failure
to boot: the durable queue would take down the process it exists to protect.
Loading therefore salvages what it can and carries on. Three things follow:

- **The damage is reported at error level** through `tomLog`, naming the file
  and the reason. An empty queue and a destroyed queue are otherwise identical
  at startup, which made losing one indistinguishable from a first start.
- **The unreadable content is moved to `<queue>.corrupt`** before anything is
  written back, so the next persist cannot overwrite the only surviving record
  of what was queued.
- **What survived is written back**, which is what makes a partial recovery
  real. The original has just been renamed away, so a salvage kept only in
  memory would be lost again at the next restart.

Partial damage is treated the same way as total damage, and for the same reason:
a file whose entries mostly decode loads as a *shorter* queue, which reads
exactly like a queue that had been drained. The count of dropped entries — runs
and paused jobs — goes into the message. A file that is not an object with a
`runs` array (and, when present, a `paused` object) is damage of the whole file,
a bare array included.

There is one `.corrupt` file, not one per incident, so a queue that keeps being
damaged does not fill the directory. A second corruption therefore overwrites
the first, and the report says so explicitly — discarding the evidence quietly
would repeat the fault the quarantine exists to fix.

An empty or whitespace-only file is *not* corruption: it is what a
create-then-crash leaves behind. It holds no runs, but nothing was lost either,
so it loads silently.

## The Scheduler

Every `tick()` does three things, in order:

1. **Recover** — return runs whose claim has outlived `leaseTimeout` to the
   queue, subject to the rule in
   [Recovering an Interrupted Run](#recovering-an-interrupted-run). This is how
   work survives the node that was doing it. Recovery does *not* charge the run
   an attempt: a scheduler crash is not the job's fault, and charging it would
   let a crash loop consume a job's retry budget.
2. **Plan** — walk each schedule forward and enqueue the windows now due,
   including any [missed](#missed-windows) while the process was down.
3. **Dispatch** — claim what is due, win the [lease](#lease-locks), and start it.

`tick()` is public and directly awaitable, which is what makes the whole engine
testable without waiting on wall-clock time. `start()` runs a pass immediately
and then every `tickInterval`; `stop()` halts the timer but leaves the scheduler
usable; `close()` releases held leases, completing once they have landed, and
refuses further registration.

Note the third step: dispatch *starts* the runs it claims. Awaiting `tick()`
therefore awaits the pass, not the work — deliberately, so that one slow job
cannot hold up the next window of a fast one, and so `start()` does not block a
process's startup on the first batch. `drain()` is the other half: it completes
once every run in flight has finished and written its outcome to the store,
which is what a test asserting an effect, or a shutdown emptying its queue,
actually needs. `tick()` then `drain()` is a completed pass; `stop()` then
`drain()` quiesces the scheduler. In that order — draining one that is still
ticking races the timer for what "idle" means.

`runDue()` is the two together, and says what ran. It plans and dispatches
every job due up to the clock's time — read once, when it is called — and
returns when they have run, with each run as the store records it after its
attempt: `state` `succeeded`, `failed`, or `pending` with `lastError` for a
retry not yet due. It repeats pass and drain until a pass dispatches nothing
more, so a retry that falls due by then runs too, and it waits for a pass the
timer is running before its own. It is the call a test installation makes
after moving its clock ([clock](../clock/clock.md)): the scheduler's default
`clock` is `TomClock.current`, read anew each time, so a `TomControllableClock`
installed while the scheduler runs is followed.

```dart
clock.advance(const Duration(days: 1));
for (final run in await scheduler.runDue()) {
  print('${run.jobName} ${run.scheduledFor}: ${run.state.name}');
}
```

On several nodes over one job store and one lease lock, each run executes once
whichever nodes call `runDue`: a node claims a run in the store and takes its
lease before it runs it, and a node calling after another finds nothing left.

A process shutting down does not need to have kept every scheduler it built.
`TomScheduler.started` lists the schedulers of the isolate that were started
and not yet closed: `start()` adds one, `close()` removes it, and `stop()`
leaves it listed — a stopped scheduler still holds leases and may still have
runs in flight. A graceful shutdown walks it in three steps: stop every one so
no new run starts, drain them within its deadline, then close them so their
leases go back to the cluster at once instead of waiting out `leaseTtl`:

```dart
final schedulers = TomScheduler.started;
for (final scheduler in schedulers) {
  scheduler.stop();
}
await Future.wait(schedulers.map((s) => s.drain()))
    .timeout(deadline, onTimeout: () => const []);
for (final scheduler in schedulers) {
  await scheduler.close();
}
```

`started` answers a snapshot, so closing the schedulers while walking it is
safe. `TomServer.shutdown` in `tom_core_server` does exactly this.

Two settings shape the rhythm rather than the semantics, and both exist because
several nodes share one queue:

| Setting | Default | Why |
| --- | --- | --- |
| `maxCatchUpPerTick` | 20 | A pass enqueues at most this many catch-up windows across *all* jobs. A long outage otherwise produces a burst of backlog that starves the runs that are due now; the remainder is planned by the following ticks, so nothing is lost, only spread. |
| `tickJitter` | 0.1 | Each idle interval is shortened by up to this fraction, at random. N nodes started by the same deployment would otherwise wake in lockstep for the lifetime of the cluster and contend on every single tick. Jitter, not partitioning, is the answer — it costs nothing and needs no coordination. |

The jitter is downward-only, so a tick never happens *later* than
`tickInterval`: lateness is the property schedules care about.

Every constructor argument whose range matters is checked at construction, each
under its own `TomScheduleException` code:

| Code | Raised when |
| --- | --- |
| `schedule.scheduler.tick_interval` | `tickInterval` is not positive |
| `schedule.scheduler.lease_timeout` | `leaseTimeout` is not positive |
| `schedule.scheduler.lease_ttl` | `leaseTtl` is not positive |
| `schedule.scheduler.renew_interval` | `leaseRenewInterval` is not shorter than `leaseTtl` |
| `schedule.scheduler.lease_timeout_renewal` | `leaseTimeout` is not longer than `leaseRenewInterval` |
| `schedule.scheduler.runs_per_tick` | `maxRunsPerTick` is below 1 |
| `schedule.scheduler.catch_up_per_tick` | `maxCatchUpPerTick` is below 1 |
| `schedule.scheduler.tick_jitter` | `tickJitter` is outside `[0, 1)` |

Each of these values has a way of failing that produces no error and no output
— a zero dispatch budget claims nothing on every pass while planning keeps
filling the queue, a zero lease timeout abandons every run the instant it is
claimed — so the constructor is the last place the mistake is still cheap to
see. A closed scheduler refuses `register` and `start` with
`schedule.scheduler.closed`: it cannot be reused.

Dispatch does **not** await the work it starts — a slow job must not hold up the
next window of a fast one — so completion, the store write and the lease release
all land in later turns of the event loop.

## Missed Windows

When a scheduler starts and finds windows in the past, `missedWindowPolicy`
decides:

| Policy | Behaviour |
| --- | --- |
| `skip` | Enqueue nothing; raise an alert with the count |
| `runOnce` | Enqueue only the most recent missed window |
| `runAll` | Enqueue every missed window, up to `catchUpLimit` |

A catch-up run is dated to the window it missed but is due *now*, so the body
still sees the right `scheduledFor`. Windows dropped because `catchUpLimit` bit
are alerted rather than silently discarded.

**First sight anchors on the present.** A newly registered job does not replay
its entire history — the scheduler has no record of it, so there is nothing to
catch up on.

**A planned window survives, whatever the policy says.** The policy governs
windows the schedule would *produce* after the last one on record; once a window
has been written to the store it is durable state and is simply late. This is
most visible with `TomOnceSchedule`: a deadline planned before an outage fires
when the process comes back, under `skip` as much as under `runAll`, and fires
exactly once — because from the instant onwards `nextFireAfter` answers `null`,
so there is no second window to plan.

**A job that can never run says so.** The two cases are a recurrence that cannot
match (`0 0 30 2 *` is February 30th) and a one-shot whose instant had already
passed when the job was *first* registered — the second is what a deadline
restored at start-up after a long outage looks like. Neither has a record to
measure "missed" against, so no missed-window policy applies; instead the
scheduler raises a `neverFires` alert carrying the schedule, once per job rather
than once per tick. Without it, a job that can never run would be
indistinguishable from one that is merely not due yet.

That alert is only trustworthy if `null` means *never* rather than *not within
the window*, so the cron search horizon is nine years and the calendar one the
same nine years in months. Four would seem to cover a leap cycle, but February
29th skips 2100 — divisible by 100, not by 400 — so the widest gap between two
of them is the eight years from 2096 to 2104, and a search starting on the first
of those needs one year more than the gap. A shorter horizon would report a
perfectly satisfiable job as `neverFires`.

## Recovering an Interrupted Run

A claim that outlives `leaseTimeout` means its holder is gone. It can mean
nothing else, because a running attempt renews its claim every
`leaseRenewInterval` — with or without a lock — so a slow but healthy attempt
keeps its claim fresh however long it runs. `leaseTimeout` is therefore how long
a dead node's run waits to be recovered, and it has no relation to any job's
`timeout`: a job may be allowed an hour while the lease timeout is fifteen
minutes, and neither number needs checking against the other. The one relation
that does exist — `leaseTimeout` above `leaseRenewInterval`, or a live claim
lapses between two renewals — is between two of the scheduler's own arguments,
and the constructor enforces it.

What to do with the recovered run depends on how far it got, and re-queueing
everything is not safe by default:

| The run | Recovered as | Because |
| --- | --- | --- |
| claimed, never started (`startedAt == null`) | back to `pending` | Nothing happened, so nothing can be repeated. No opt-in needed, ever. |
| started, and the job sets `requestsRecovery` | back to `pending` | The job has stated that re-running a partial execution is safe. |
| started, and the job does not | `failed`, with `TomJobStore.recoveryDeclinedError` | It may have sent the email, charged the card or written half the file. |

The default is the safe one: `requestsRecovery` is `false` unless a job asks.

```dart
@tomReflector
@TomScheduledJob(name: 'rebuild-index', cron: '@hourly', requestsRecovery: true)
class RebuildIndexJob extends TomJobBase { /* … */ }
```

The declined case is *written off explicitly* rather than left in place, and
raises a `recoveryDeclined` alert. An operator reading the row must be able to
see why the run was not attempted again, not find a gap and have to reconstruct
it.

This is the distinction `startedAt` exists for, and it is also why `markStarted`
is a store operation rather than a field the node keeps: the decision is made by
a *surviving peer*, reading state the departed node wrote before it died.

### And what the losing node must not do

Recovery has a second half, easy to miss because it lives on the *other* node.
The departed holder is not always dead — often it is merely slow, or was
partitioned away, and it comes back still holding the run object and still
intending to report an outcome. By then the run may have been re-queued,
re-claimed, finished by someone else, or purged away entirely.

So every transition out of a claim — `release`, `markStarted`, `renewClaim`,
`complete` and `fail` — **records a run; it never creates or overrules one**.
Each is a no-op unless the store still holds the run, still holds it as
`running`, *and* still holds it under the claim being presented. A late
`renewClaim` would otherwise keep recovery off a run already reassigned; a late
`fail` with a `retryAt` would charge an attempt to the node that holds it now; a
late `complete` would overwrite a peer's outcome with a stale one.

#### Why the state is not enough on its own

The third condition is the one the first two cannot express. Consider exactly
the case the lease timeout exists for: a node claims run R, is partitioned, and
its lease lapses. `recoverAbandoned` re-queues R, a peer claims it, and R is
`running` again — owned by someone else. The original node comes back and calls
`complete(R)`. The row exists; its state is `running`; both state guards pass.
The peer's in-flight attempt is silently overwritten, and the peer then
heartbeats a run the store already calls `succeeded`.

So the transitions do not take a run. `claimDue` hands back a **`TomJobClaim`**
— a ticket for one particular claim — and every transition takes that instead:

```dart
for (final claim in await store.claimDue(now, nodeId)) {
  await store.markStarted(claim, clock());
  // …
  await store.complete(claim, clock());
}
```

This is the arrangement `TomLeaseLock` has always used — `acquire` returns a
`TomLease`, `renew` and `release` take it back — and it is here for the same
reason: recording an outcome for work you never claimed should not be something
the API lets you *say*.

What the ticket identifies is neither the run nor the node, but **this claim of
this run**. The owner alone will not do, because a node can re-claim a run it had
previously lost, and its first attempt's outcome would then be accepted as its
second's. The fence is therefore `claimToken`: a counter that rises on every
claim of the run and never repeats, so two claims are orderable — precisely
`TomLease.token`, for precisely the same reason. That the queue lacked one while
the lock had one is why the two could disagree about who held a run.

`claimedAt` looks like a cheaper answer, since it is already stored and already
distinguishes two claims. It cannot serve: it is the **heartbeat**, and
`renewClaim` moves it forward while the attempt runs. A ticket fenced on it would
be invalidated by the first heartbeat of the very attempt it certifies, and the
claimant would quietly lose the right to report its own outcome. The identity has
to be the thing that does not move — which is exactly why the lock separates
`token` from `expiresAt`.

The worst case is the one that leaves no trace. `purgeFinished` is the only
thing bounding the store, and it deletes on `completedAt`. A `complete` arriving
after the purge would *re-insert* the row — stamped with the current time, so
its retention clock starts over and it outlives every subsequent cutoff. The
queue then grows without bound, one straggler at a time, and nothing in it looks
wrong.

The rule costs nothing when nothing went wrong: a run this node still owns is
`running` by definition. It is what lets a runner report an outcome without
first re-reading the store, and `test/contracts/scheduling_contract.dart`
asserts it, so every store implementation inherits the check.

## Retries, Backoff and Timeouts

`TomRetryPolicy` grows the wait exponentially from `initialBackoff` by
`multiplier`, bounded by `maxBackoff`, with `jitter` that only ever *lengthens*
the wait — so a fleet that failed together does not retry together. `maxAttempts`
counts the first attempt, so `TomRetryPolicy.none` (`maxAttempts: 1`) fails
without retrying. The default is three attempts, 30 s initial backoff, doubling,
capped at 30 min, with 10 % jitter.

`maxBackoff` bounds the delay **after** jitter, so the exponential curve
plateaus at `maxBackoff / (1 + jitter)` — 27 min 16 s under the default 30 min
ceiling — and jitter fills the gap up to it. Reserving that headroom rather than
capping the jittered value is what keeps the spread alive once every job has
saturated, which is the state a long outage leaves a fleet in and precisely the
pile-up jitter exists to prevent.

`TomRetryPolicy`'s fields have ranges, and a value outside them throws a
`TomScheduleException` naming the job:

| Field | Range | Key |
| --- | --- | --- |
| `maxAttempts` | at least 1 | `schedule.retry.max_attempts` |
| `multiplier` | at least 1 | `schedule.retry.multiplier` |
| `jitter` | `0..1` | `schedule.retry.jitter` |
| `initialBackoff` | not negative | `schedule.retry.initial_backoff` |
| `maxBackoff` | positive | `schedule.retry.max_backoff` |

The check
runs when a `TomJobDefinition` adopts the policy, not in the policy's own
constructor: that constructor must stay `const` so a policy can appear in a
`@TomScheduledJob(retry: …)` annotation, and a `const` constructor has no body to
throw from. The placement is also the honest one — an unattached policy governs
nothing, so the moment a bad value starts producing wrong answers is the moment a
job adopts it, and only then is there a job name to put in the message.

An attempt that overruns `timeout` is failed and retried like any other failure
— but the retry waits for the timed-out body to settle, because the body cannot
be cancelled and is still the one execution the overlap rule is about. See
[Where the duplicate comes from](#where-the-duplicate-comes-from).
A **body factory that throws** is different: that is a permanent defect, not a
transient failure, so the run fails outright rather than retrying identically
four more times.

## Priority

`TomJobDefinition.priority` — `priority:` on `@TomScheduledJob` — is an `int`,
`0` unless a job sets it. The scheduler copies it onto every run it plans
(`TomJobRun.priority`), and `claimDue` takes due runs **most urgent first**:
descending priority, and among runs of equal priority the order they were
queued in. A negative priority is allowed and goes behind the default.

```dart
@tomReflector
@TomScheduledJob(name: 'billing-close', cron: '0 1 * * *', priority: 10)
class BillingCloseJob extends TomJobBase { /* … */ }
```

Priority orders the claim and nothing else. It decides which due run a pass
takes when it cannot take them all — `maxRunsPerTick`, a busy worker pool, a
backlog after an outage — and it does not make a run due earlier, preempt one
already running, or lift the overlap rule. A run carries the priority its job
had when it was planned, so every node sharing the store orders it the same way;
changing a job's priority applies to the windows planned after the change.

## Pausing a Job

`TomScheduler.pauseJob(name)` holds a job's runs back without unregistering it,
on every node sharing the store; `resumeJob(name)` lets them go, and
`pausedJobs()` lists the paused jobs with the instant each was paused. The pause
lives in the store (`TomJobStore.pauseJob`, `resumeJob`, `pausedJobs`), not in
the scheduler, so it outlives a restart wherever the store does.

While a job is paused:

- **No run of it is claimed.** `claimDue` passes over its runs, and `backlog`
  leaves them out: a paused job is waiting by decision, not falling behind.
- **A run already executing is not interrupted.** The pause stops what starts
  after it.
- **A clock-driven job plans no window.** On `resumeJob` the windows it missed
  are dealt with by its [`TomMissedWindowPolicy`](#missed-windows), exactly as
  windows missed while the scheduler was down; a window planned before the pause
  is already in the queue, and runs once the job is resumed.
- **An event job keeps enqueueing its events**, which wait in the queue. An
  event is data, and pausing a job is not a way to lose it.

Pausing a paused job keeps the instant of the first pause; resuming a job that
is not paused does nothing. Both refuse on a closed scheduler
(`schedule.scheduler.closed`).

## Checkpoints

A long body — an import of a million rows, a sweep over every tenant — that
fails halfway would start again from the first row when its run is retried or
recovered. A **checkpoint** is the body's own note of how far it got: an opaque
JSON map it saves whenever it chooses, stored with the run
(`TomJobRun.checkpoint`) and handed to the next attempt.

The body reaches its run through **`TomJobRunContext`**:

```dart
class ImportOrders extends TomCommand {
  @override
  Future<Object?> execute() async {
    final context = TomJobRunContext.require();
    var offset = context.checkpoint?['offset'] as int? ?? 0;
    while (true) {
      final batch = await readBatch(offset, 500);
      if (batch.isEmpty) return null;
      await writeBatch(batch);
      offset += batch.length;
      if (!await context.saveCheckpoint({'offset': offset})) return null;
    }
  }

  // Your own work — not framework API.
  Future<List<Object?>> readBatch(int offset, int count) async => const [];
  Future<void> writeBatch(List<Object?> batch) async {}
}
```

| Member | What it gives |
| --- | --- |
| `TomJobRunContext.current` | The context of the run the calling code executes, or `null` outside a job body. |
| `TomJobRunContext.require()` | The same, throwing `schedule.run_context.missing` outside a job body — code that saves a checkpoint and is not running as a job is a mistake worth hearing about. |
| `runId`, `jobName` | The run and its job. |
| `checkpoint` | The checkpoint this attempt started from, or the last one it saved; `null` when there is none. |
| `saveCheckpoint(map)` | Stores `map` as the run's progress, replacing the previous one; `null` clears it. Completes with `true` once stored, with `false` when the run is no longer this attempt's. |

What the map means, and how a body continues from it, is the job's business;
the framework stores it and hands it back. Three rules fix the rest:

- **A checkpoint is kept across retries and recovery.** A retried attempt and a
  recovered run start from the last checkpoint saved; a run that succeeds or
  fails for good keeps its last one in the store.
- **Recovery does not change.** A started run is re-queued only when its job
  sets `requestsRecovery` — see
  [Recovering an Interrupted Run](#recovering-an-interrupted-run). The work done
  after the last checkpoint may have happened, so the body still has to
  tolerate repeating that stretch; what the checkpoint saves is repeating
  everything before it.
- **A body that never saves one restarts from the beginning**, every time.

`saveCheckpoint` answers `false` when the attempt's claim no longer holds the run
— its lease was lost, or the attempt timed out and a later one took over. Whoever
holds the run now continues from the checkpoint it was handed, so a body that
sees `false` stops: whatever it does next is not the run's progress. Two
refusals throw a `TomScheduleException`:

| Key | Raised when |
| --- | --- |
| `schedule.job.checkpoint` | The map is not JSON-encodable (`TomJobStore.encodeCheckpoint`); nothing is stored |
| `schedule.job.checkpoint_failed` | The store could not write it |
| `schedule.run_context.missing` | `TomJobRunContext.require()` was called outside a job body |

The store keeps a copy, so a body that goes on mutating its map after saving
does not change what was stored.

### Where a save goes

The scheduler dispatches every body inside a **`TomJobRunCommand`**: a command
wrapping the body's own, which runs it inside its `TomJobRunContext` and under
a request id of its own (see
[The ids a run logs under](#the-ids-a-run-logs-under)). Because it
is a command, it crosses an isolate hop with the body — on a
`TomWorkerPoolJobDispatcher` as much as inline. A save travels as a message to a
port the scheduler opened for that attempt, and the scheduler writes it with
`TomJobStore.saveCheckpoint` under the attempt's `TomJobClaim`; the answer comes
back on a reply port. `saveCheckpoint` therefore completes only once the
checkpoint is stored, wherever the body runs. The port stays open until the body
settles, not until the attempt ends, so a body that outlived its timeout is
still answered — with `false`.

## Running More Than One Node

Point two schedulers at one shared store and both will try to claim the same due
run. Whether that is a problem depends on the store:

- A **`TomMemoryJobStore`** is not shared across processes at all.
- A **`TomFileJobStore`**'s claim *is* atomic between every store sharing the
  file: each operation holds a file mutex and re-reads the queue, so the second
  of two racing claims finds the run taken — see
  [Shared by several processes](#shared-by-several-processes).
- A **`TomSqlJobStore`**'s claim *is* atomic: it is a conditional `UPDATE` and
  the database picks the winner.

For both shared stores the lock is still worth having. A claim decides who runs
a *run*; it cannot see the *job*. Two windows of a job with `allowOverlap:
false` are two runs, each correctly claimed by a different node — only a lease
on the job's name keeps them from executing at once. The lock also fences a
node paused past its lease.

The `lock` is the arbiter that makes the answer uniform:

```dart
final lock = TomFileLeaseLock('var/locks');

final scheduler = TomScheduler(
  store: TomFileJobStore('var/jobs.json'),
  dispatcher: const TomInlineJobDispatcher(),
  ownerId: Platform.localHostname,   // must differ per node
  lock: lock,
  leaseTtl: const Duration(minutes: 1),
);
```

**`ownerId` must be distinct per node.** It is what the lock uses to tell holders
apart; two nodes sharing one would each treat the other's lease as their own.

The dispatch path becomes: claim from the store → acquire the lease → run →
release. A node that claims but cannot win the lease **hands the claim straight
back**, so a peer can take it on its very next tick rather than waiting out a
store lease, and the run is *not* charged an attempt for losing a race.

With no `lock`, behaviour is exactly the single-node behaviour — the lock is
opt-in and costs nothing when absent.

### What the lease is taken on

The resource key *is* the policy:

| `allowOverlap` | Lease resource | Effect |
| --- | --- | --- |
| `false` | `job:<name>`, or `job:<name>@<tenant>` for a run of a tenant | The whole cluster runs at most one of this job at a time — per tenant |
| `true` | `run:<id>` | Concurrent windows are fine; no single window runs twice |

The lease is held for as long as the body executes, not merely for as long as
the scheduler waits for it: a body that outlives its `timeout` keeps the lease,
renewed by the heartbeat, until it settles, so no peer can start its retry
beside it.

The two keys differ in one more way that matters. A `run:<id>` is taken once and
never again, so when the run ends its record is dead weight and the scheduler
**forgets** it. A `job:<name>` is taken again on every window, so its record is
kept — released, not deleted — because forgetting it would restart its fencing
tokens at 1, and a token that repeats cannot tell a stale holder from a live one.
`TomLeaseLock.forget` therefore takes a `TomOneShotResource`, not a `String`: the
run key is built as `TomOneShotResource.run(runId)`, and a job name cannot reach
`forget` without being explicitly declared one-shot.

## Runs and Tenants

A run can belong to a tenant (see
[Tenant Context](../context/context.md#tenant-context)). `TomJobRun.tenant`
records it, and the scheduler keeps every tenant's work apart:

- **The body runs inside the run's tenant.** The job's body factory is called in
  the tenant's zone, and the command it returns is wrapped in a
  `TomTenantScopedCommand`, which re-enters the tenant when it executes. A body
  dispatched to a worker isolate therefore still sees
  `TomTenantContext.currentId` — the zone does not cross the isolate boundary,
  the command does.
- **A window is per tenant.** `TomJobStore.findWindow` takes a `tenant:` and
  looks a windowed run up for that tenant only, so two tenants' events in the
  same instant are two runs, not one collapsed into the other.
- **`allowOverlap: false` serialises per job and tenant.** The rule exists for a
  body that reads and rewrites the same rows, and two tenants' runs never touch
  the same rows: one tenant's long run never holds up another tenant's. The
  cluster lease is taken on `job:<name>@<tenant>` accordingly.

An event-triggered job learns its tenant from the event, not from the zone — a
stream listener runs in the zone it subscribed in. Add a `TomTenantEvent` to the
job's stream; the run records `event.tenant` and carries `event.payload`:

```dart
events.add(TomTenantEvent('acme', {'invoice': 42}));
// In a tenant's context, the same without naming it:
events.add(TomTenantEvent.inCurrentTenant({'invoice': 42}));
```

A plain event is a run of no tenant. A periodic job runs outside any tenant
unless it declares the tenants it is planned for — see below.

**A tenant's runs can be held.** `TomScheduler.tenantGate`, a predicate over a
tenant id shared by every scheduler of the isolate, is asked for each due run
of a tenant as it is claimed; a run whose tenant it refuses is not claimed and
stays `pending`, to run once the gate lets it through. `null` — the default —
holds nothing, and a run of no tenant is never held. `tom_core_server`'s tenancy
installs it, so a suspended tenant's queued work waits for the tenant to be
resumed.

**A tenant's runs can be cancelled and purged.** `TomJobStore.cancelTenantRuns`
fails a tenant's pending runs with `TomJobStore.tenantRemovedError`, so they
never run and their record stays — what removing a tenant does; a run already
executing finishes. `TomJobStore.purgeTenant` deletes every run of a tenant,
finished or not — what purging one does.

### A job planned per tenant

A clock-driven job that does each tenant's work declares it
(`TomJobDefinition.tenants`, or `tenants:` on `@TomScheduledJob`) rather than
looping over the tenants in its body:

```dart
TomJobDefinition(
  name: 'invoices.remind',
  schedule: TomCronSchedule('0 7 * * *'),
  // Every active tenant of the type `standard`, and once outside any tenant.
  tenants: const TomJobTenants(types: ['standard'], system: true),
  body: (run) => RemindCommand(), // runs in run.tenant
);
```

At every pass the scheduler asks `TomScheduler.tenantsFor` — installed by
`tom_core_server`'s tenancy — for the active tenants of `types` (every type when
empty) and plans each one's windows on its own: a run per tenant per window,
`TomJobRun.tenant` set, the body built and run inside it. With `system: true`
the job is also planned once outside any tenant, for the deployment's own
tables. Each tenant is anchored on its own history
(`TomJobStore.lastWindow(name, tenant:)`), so:

- a tenant onboarded later starts with its next window rather than replaying
  the others' history;
- a suspended tenant is not answered, so its windows are not planned while it is
  suspended; once resumed, its missed windows are caught up per the job's
  `TomMissedWindowPolicy`, and a `windowsMissed` alert names it
  (`TomJobAlert.tenant`);
- each tenant's run is claimed, leased and retried on its own — a slow or
  failing tenant does not hold up the others.

Without a resolver installed — a deployment without tenancy — the job is planned
once, outside any tenant, like an undeclared one. Only a clock-driven job takes
`tenants`: an event job's run belongs to its event's tenant, and declaring
tenants on one is refused (`schedule.job.tenants_not_clock_driven`).

## Lease Locks

A `TomLeaseLock` is a distributed lock with an expiry. The expiry is not
optional: a plain mutual-exclusion lock whose holder dies is held forever, so
every distributed lock is a lease. Three mechanisms manage the consequences:

- **TTL** — a lease lapses at `expiresAt` whether or not its holder is alive.
  This is what makes holder death self-healing.
- **Renewal** — a heartbeat pushes the expiry forward while the work runs, every
  `leaseRenewInterval` (a third of `leaseTtl` by default). This decouples the TTL
  from job duration: without it the TTL would have to exceed the slowest possible
  run, and a dead node would then block its work for exactly that long. With it,
  the TTL can be short *and* long jobs stay safe.
- **Fencing tokens** — `TomLease.token` strictly increases per resource across
  acquisitions. A protected resource that records the highest token it has seen
  and rejects anything lower will reject a stale holder's late write. This is the
  only mechanism that survives a pause longer than the TTL, and it is why the
  guarantee above distinguishes token-checking resources from everything else.

### Choosing a substrate

The rule: **the lock must live in the same failure domain as the job store it
guards.** A lock in a different store can be healthy while the queue is
unreachable, at which point a node holds a valid lease over work it cannot see
and no reconciliation exists.

| Store | Lock | Shared by | Use for |
| --- | --- | --- | --- |
| `TomMemoryJobStore` | `TomMemoryLeaseLock` | nothing — one process | tests, single-process work |
| `TomFileJobStore` | `TomFileLeaseLock` | a filesystem | one host, or nodes on a shared mount |
| `TomSqlJobStore` | `TomSqlLeaseLock` | a database | **a cluster — the production choice** |

**For a multi-node deployment, take the relational pair.** `TomSqlJobStore` and
`TomSqlLeaseLock` live in `tom_core_server` (documented in
`tom_core_server/doc/scheduling.md`) and are implementations of these same two
contracts — nothing here is extended or narrowed for them, and they are verified
against this package's own parameterised contract suite rather than against tests
written to fit them. Point both at the same `TomDataSource`:

```dart
import 'package:tom_core_server/tom_core_server.dart';

final scheduler = TomScheduler(
  store: TomSqlJobStore.named('main', createSchema: false),
  dispatcher: const TomInlineJobDispatcher(),
  ownerId: Platform.localHostname,   // must differ per node
  lock: TomSqlLeaseLock.named('main', createSchema: false),
  leaseTtl: const Duration(minutes: 1),
);
```

The relational pair also offers what only a cluster can use: an optional roll
call (`TomSqlSchedulerNodes`) that notices a departed *node* rather than only an
expired lease, so its work is recovered within a poll interval instead of a whole
lease timeout, and is attributed to the host that left. It is an accelerator —
the lease TTL remains the correctness floor either way. See
`tom_core_server/doc/scheduling.md`.

The file pair remains correct wherever every node mounts the same filesystem —
the store's tests share one file between separate stores and separate isolates,
and two schedulers over one file and one file lock run a window once — but most
clusters do not have a shared mount, and all of them have a database.

`TomFileLeaseLock` coordinates separate processes through a shared directory,
built on `File.createSync(exclusive: true)` — `O_EXCL`, an atomic test-and-set
shared by every process on the filesystem. Each resource owns a directory and
each acquisition creates a file named after its own fencing token, so taking over
a lapsed lease at token 3 means creating `4.lease` exclusively: every contender
computes the same next token and the kernel picks the one winner. Nothing is ever
briefly absent, so no late arrival can mistake a takeover in progress for a free
resource. A resource has to have a name for its directory to have one, so an
empty resource name is refused with `schedule.lease.unnamed_resource`.

It assumes exclusive-create is atomic between the processes sharing the
filesystem. That holds locally and on a well-behaved network filesystem, but
network filesystems vary. Clocks are compared across nodes only through expiry
timestamps, so **`leaseTtl` must comfortably exceed the fleet's worst clock
skew**.

## Observability

Everything worth an operator's attention arrives as a `TomJobAlert` on
`onAlert`, which defaults to structured logging.

| Kind | Meaning | Default level |
| --- | --- | --- |
| `attemptFailed` | An attempt failed; `retryAt` says when the next one is | warn |
| `timedOut` | An attempt overran `timeout`. The body is still running and holds its job until it settles — see `overrunningCount` | warn |
| `runFailed` | Every attempt is spent; the run is terminally failed | error |
| `runAbandoned` | A claim outlived `leaseTimeout` and was returned to the queue | error |
| `recoveryDeclined` | A run was interrupted mid-execution and *not* re-queued, because its job does not set `requestsRecovery` | error |
| `windowsMissed` | Windows the missed-window policy or `catchUpLimit` dropped | warn |
| `neverFires` | The job's schedule will never produce a window — `schedule` says which | warn |
| `lockContended` | A peer holds this job's lease; conceding | debug |
| `leaseStolen` | Took over from a holder that vanished — `lease` names it | warn |
| `leaseLost` | **Lost the lease mid-run.** Another node may now be executing it | error |

`lockContended` is debug on purpose: in a healthy cluster it fires once per job
per window for every node that did not win, and a warning that fires constantly
is a warning operators learn to ignore. `neverFires` is raised once per job per
scheduler for the same reason: the condition is re-detected on every planning
pass and cannot resolve itself, so repeating it would drown the channel.
Re-registering the job arms it again — a corrected registration that is still
wrong is news.

Three questions and where they are answered:

- **Who holds this resource, and until when?** `lock.inspect(resource)` returns a
  `TomLeaseInfo` without acquiring anything. `describe()` renders it for a log
  line or a diagnostics endpoint.
- **What is *this* node sitting on?** `scheduler.heldLeases`.
- **What happened to a run whose holder vanished?** `TomLeaseInfo` distinguishes
  a lease that was **released** (the node shut down cleanly — a scale-down) from
  one that merely **lapsed** (`holderVanished` — a node died mid-run). The run
  itself is recovered on the next tick and alerted as `runAbandoned`.

### The ids a run logs under

`TomJobRunCommand` runs every attempt as work of its own
(`TomRequestId.runRoot`, see [Request Id](../context/context.md#request-id)):
the attempt starts a new trace, and every structured log line it writes carries
that trace's id as both `trace_id` and `request_id` — whichever zone the
scheduler ticked in and whichever isolate the attempt runs on. Two attempts of
one run are two traces, so a retry's lines are told apart from the attempt it
repeats; `runId` is what joins them. An outbox delivery is a job run, so each
delivery attempt logs under an id of its own too.

With a tracer installed (`TomTracing`, see
[Tracing](../context/context.md#tracing)) the attempt is that trace's first
span, `job <jobName>`, with the attributes `tom.job.name` and `tom.job.run_id`,
so the spans the body opens — its SQL statements, its outgoing calls — are its
children. The tracer is installed per isolate: an attempt dispatched to a
worker-pool isolate runs there without one, and is not traced.

### Metrics

Alerts say what went wrong; the metrics say how the jobs are doing. The
scheduler records into `TomMetrics.registry` — the per-isolate registry of the
[metrics module](../metrics/metrics.md) — so the series reach Prometheus through
the server's `/metrics` endpoint and an OTLP collector through
`tom_core_server`'s exporter without any configuration on the scheduler. Every
series carries a `job` label with the job's name.

| Series | Kind | What it answers |
| --- | --- | --- |
| `tom_job_start_lag_seconds` | histogram | How late an attempt started after its run became due (`runAt`). Recorded when the run is marked started. |
| `tom_job_run_duration_seconds` | histogram | How long an attempt ran, from dispatch to its outcome — succeeded, failed or timed out. |
| `tom_job_runs_total` | counter, `outcome` label | Attempts ended: `succeeded`, `retried` (failed with another attempt scheduled), `failed` (terminally). |
| `tom_job_last_success_timestamp_seconds` | observed gauge | When a run of the job last succeeded on any node, in seconds since the epoch — `TomJobRunHistory.lastSuccess(anyTenant: true)`, read at every scrape; absent until one has. |
| `tom_job_backlog` | observed gauge | How many runs are due and unclaimed — `TomJobStore.backlog`, read at every scrape. |
| `tom_job_backlog_age_seconds` | observed gauge | How long the oldest of them has been due. |

Both histograms use `tomLagBuckets` (0.1 s to an hour), because job delays are
measured in seconds and minutes rather than in the milliseconds an HTTP request
takes.

The backlog gauges exist because the start-lag histogram is silent about the
failure that matters most: **a run that nobody starts records no lag.** When no
node is taking a job's work — every node down, a lease held by a dead holder,
the job registered nowhere — the histogram simply stops receiving
observations, which reads exactly like a quiet period. A backlog that does not
drain and an age that keeps rising are the signal. They are observed from
`start()` until `close()` — with the last-success gauge —, so they are read
only while the scheduler runs, and
each scheduler reports only **its own registered jobs**: two schedulers sharing
one store — an application's and the messaging outbox's, which runs as the job
`messaging.outbox` in `tom_core_server` — would otherwise both report every
job. Outbox lag is therefore these series with `job="messaging.outbox"`.

Two alert rules cover most of what an operator wants:

- `tom_job_backlog_age_seconds > <a few tick intervals>` — work is due and
  nobody is taking it.
- `time() - tom_job_last_success_timestamp_seconds > <the job's period>` —
  a job has not succeeded when it should have. Every node reports the same
  value, read from the shared store, so it survives restarts and purges.

## Best Practices

- **Declare jobs with `@TomScheduledJob`.** A hand-written definition is a second
  place to keep in step with the class; reach for it only when the schedule or
  the body genuinely cannot be a constant.
- **Pin `name:` when renaming a job that is already running in production.** The
  name is the store key, and a rename without it orphans the job's history.
- **Write idempotent bodies keyed on `run.scheduledFor`.** This is the contract,
  not a precaution.
- **Give a body that can hang a deadline shorter than its `timeout`.** The
  timeout cannot stop the body, so a body that never returns holds its job
  indefinitely; one that honours its own deadline returns and releases it.
- **Give every node a distinct `ownerId`.** Sharing one silently disables the
  lock.
- **Size `leaseTtl` against clock skew, not against job duration.** Renewal
  handles duration; nothing handles skew.
- **Do not carry state between attempts in the body factory.** It is called fresh
  per attempt, and the attempt may land on another node.
- **Use `allowOverlap: false` unless concurrent windows are genuinely safe.** It
  is the cluster-wide reading of the flag, not merely a per-process one.
- **Treat `leaseLost` as an incident.** It means two nodes believed they owned
  the same run.
- **Set `requestsRecovery: true` only when a half-finished run really may be
  repeated.** The default declines, which is the safe answer; a job that sends,
  charges or ships should keep it. `recoveryDeclined` then tells an operator that
  a run needs a human, which is better than a silent re-run.
- **Prefer `tick()` in tests.** It is awaitable, which removes wall-clock waits
  from the suite entirely. Follow it with `drain()` when the assertion is about
  what the run *did* rather than that the pass happened — otherwise the test
  needs a `pumpEventQueue()`, which is a guess dressed as a wait.

## Dependencies

| Dependency | Kind | Imported by | For |
| --- | --- | --- | --- |
| `dart:async` | dart | `job_definition.dart`, `job_run_context.dart`, `scheduler.dart` | `Completer`, `Future`, `StreamSubscription`, `Timer`, `unawaited`; `Zone` and `runZoned`, which carry a body's `TomJobRunContext` |
| `dart:convert` | dart | `job_store.dart`, `file_job_store.dart`, `file_lease_lock.dart` | `base64Url`, `jsonDecode`, `jsonEncode`, `utf8` |
| `dart:io` | dart | `file_job_store.dart`, `file_lease_lock.dart` | `TomFileJobStore` and `TomFileLeaseLock` only — which is why those two files are exported by `tom_core_kernel_io.dart` and the rest of the module by the platform-neutral barrel |
| `dart:isolate` | dart | `job_run_context.dart`, `scheduler.dart` | `SendPort` and `ReceivePort`, the channel a checkpoint save travels through |
| `dart:math` | dart | `job_definition.dart`, `file_job_store.dart`, `scheduler.dart` | `Random` and `pow`; in `file_job_store.dart`, the random part of `TomFileJobStore`'s mutex owner |
| `tom_basics` | package | `file_job_store.dart`, `file_lease_lock.dart`, `lease_lock.dart`, `scheduler.dart` | `tomLog`, the default `onAlert` sink; `tomNow` / `tomSystemNow`, the clocks its time reads go through |
| `tom_reflection` | package | `scheduled_job.dart` | `ClassMirror`, which appears in `TomScheduledJobs.discover`'s own signature. The whole of [Declaring a Job](#declaring-a-job) rests on it |
| [context](../context/context.md) | module | `job_run_context.dart`, `scheduler.dart` | `TomTenantContext` and `TomTenantEvent` — a run's body runs inside its tenant; `TomRequestId.runRoot`, under which every attempt runs as the root span `job <jobName>` |
| [isolate_pooling](../isolate_pooling/isolate_pooling.md) | module | `job_definition.dart`, `job_run_context.dart`, `scheduled_job.dart`, `scheduler.dart` | `TomCommand`, which *is* the job body type and what `TomJobRunCommand` extends; `TomWorkerPool` for `TomWorkerPoolJobDispatcher`; `TomTenantScopedCommand`, which re-enters a run's tenant when its body executes |
| [little_things](../little_things/little_things.md) | module | `file_job_store.dart`, `schedule.dart`, `scheduled_job.dart`, `scheduler.dart` | `TomException`, base of `TomScheduleException` and `TomScheduledJobException`, whose key a refused checkpoint save carries back to the body; `tomWriteFileAtomically` for `TomFileJobStore` |
| [metrics](../metrics/metrics.md) | module | `scheduler.dart` | `TomMetrics.registry` and its instruments — the `tom_job_*` series of [Metrics](#metrics) |
| [reflection](../reflection/reflection.md) | module | `scheduled_job.dart` | The global `tomReflector` and the `@tomReflector` annotation — the only query the scan has |
| [shutdown_cleanup](../shutdown_cleanup/shutdown_cleanup.md) | module | `scheduler.dart` | `TomClosable`, implemented by `TomScheduler` |

The two reflection rows are the ones that cost something. Declaring a job by
annotation means the declaring package needs a **reflection generation step**:
`tomReflector` answers from generated reflection data, so a package with
`@TomScheduledJob` classes names its entry points under `generate_for` in the
`tom_reflection_generator:` section of its `buildkit.yaml` and runs
`buildkit :reflectiongenerator` before the scan can see anything. This
package does exactly that for its own samples
([`example/run_all_samples.reflection.dart`](../../example/run_all_samples.reflection.dart)).
Hand-written `TomJobDefinition`s need none of it — the build step is the price
of the annotation path, not of the module.
