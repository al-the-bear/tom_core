# Tom Core Kernel API Reference: Isolate Pooling Module

A framework for spawning and managing worker isolates for concurrent task
execution, with bidirectional communication, self-executing commands, pluggable
executors, and load-balancing worker pools.

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomWorkerException](#tomworkerexception)
  - [TomWorkerDiedException](#tomworkerdiedexception)
  - [TomExecutor](#tomexecutor)
  - [TomCommand](#tomcommand)
  - [TomWorkerContext](#tomworkercontext)
  - [TomWorker](#tomworker)
  - [TomWorkerPool](#tomworkerpool)
  - [TomTenantScopedCommand](#tomtenantscopedcommand)
  - [TomCommandDispatcher](#tomcommanddispatcher)
  - [TomCreatorChannel](#tomcreatorchannel)
- [Global Functions and Constants](#global-functions-and-constants)

## Overview

Source: `lib/src/tombase/isolate_pooling/tom_worker.dart`,
`lib/src/tombase/isolate_pooling/tenant_scoped_command.dart`.

The Isolate Pooling module manages Dart isolates for parallel processing.
`TomWorker` spawns a worker isolate and manages bidirectional communication with
it, letting the creator send commands (`executeCommand`) and the worker call
back into the creator (`sendToCreator` / `executeInCreator`). Work is expressed
either as a self-executing `TomCommand` (data plus behavior, its `execute` run
automatically) or as an arbitrary object handled by registered `TomExecutor`
instances, which are tried in order until one returns something other than
`TomExecutor.noResult`. Should the whole chain decline — or should the worker
have no executor registered at all — the command is still answered, with
`TomExecutor.notHandled`, so `executeCommand` always resolves; the creator-bound
direction answers an unclaimed command the same way. A result is sent as the
handler returned it, so a `null` answer arrives as `null` in either direction
and is never confused with the unclaimed case. A command that
*throws* rethrows on the caller's side instead of resolving, carrying the
original exception object so it can be caught by type; both directions behave
identically, and only an exception that cannot cross a port (one holding a
closure or a port) degrades to a `RemoteError` built from its `toString()`.
`TomWorkerContext` carries the environment/platform
configuration and initialization hooks used when spawning. `TomWorkerPool`
manages several workers, distributing commands across them and queuing when all
are busy — and, when a `healthCheckInterval` is supplied, supervises their
liveness so a dead worker fails its in-flight command and is replaced.
`TomWorkerException` signals worker communication and state errors;
`TomWorkerDiedException` signals that a supervised worker's isolate terminated
unexpectedly — raised by `TomWorker` itself for any worker supervised via
`superviseExit`, with or without a pool.

The whole surface below is **native-only**: it is built on `dart:isolate`,
which both web compilers mark as unsupported. Nothing here has a web
implementation, and the `TomPlatform` a context carries is data rather than a
target switch — see `TomWorkerContext.tomPlatform`.

## Class Hierarchy

```
TomException  (kernel)
    ├── TomWorkerException
    └── TomWorkerDiedException

TomExecutor

TomCommand
    └── TomTenantScopedCommand

TomWorkerContext

TomWorker

TomCommandDispatcher  (interface)
    └── TomWorkerPool

TomCreatorChannel  (interface)
```

## Classes

### TomWorkerException

Exception thrown when worker-related operations fail, e.g. starting an isolate
without a configured SendPort, sending to the creator from the creator isolate,
executing on a closed `TomWorkerPool`, a startup that never reaches ready, or
general worker communication failures.

- **Extends:** `TomException`

#### Constructors

```dart
TomWorkerException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
  String? uuid,
  TomServerCallError? serverCallError,
})
```

### TomWorkerDiedException

Exception completing every request that was still in flight when a supervised
worker's isolate terminated unexpectedly — an uncaught error, `Isolate.kill`, or
an out-of-memory kill. Without supervision such requests hang on their completer
forever.

Raised by `TomWorker._handleUnexpectedDeath`, so **any** worker supervised via
`TomWorker.superviseExit` produces it — a bare standalone worker just as much as
one inside a pool. `TomWorkerPool` is a client of that mechanism, not its
source: it registers the same callback and uses it to respawn.

The failed command is **not** re-dispatched: re-running work that may already
have produced side effects risks executing non-idempotent work twice. Recovery
means restoring capacity — a pool respawns a replacement automatically, a bare
worker leaves that to your `onDeath` callback — while the caller observes the
failure and decides how to react.

The caller is resumed **before** the `onDeath` callback runs: the request
completers are `Completer.sync()`, so state maintained by the supervisor (a
pool's `workerCount`, for instance) is still stale inside the `catch`.

- **Extends:** `TomException`
- **Key:** `isolate.worker_died.in_flight_request`
- **Parameters:** `isolateName` — the `name` of the worker that died

#### Constructors

```dart
TomWorkerDiedException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
  String? uuid,
  TomServerCallError? serverCallError,
})
```

### TomExecutor

Abstract base class for command executors that handle messages in worker
isolates. Executors are called in order until one produces a result other than
`noResult`; when none does, the caller receives `notHandled`.

#### Static Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `noResult` | `Object` | Sentinel returned from `execute` to indicate the command was not handled, letting the next executor in the chain try it. The dispatch consumes it: a caller of `executeCommand` or `executeInCreator` never receives it. Identity-compared — it has no value equality. |
| `notHandled` | `Object` | What the dispatch answers, in either direction, when nothing claimed a command — the chain declined end to end, or no executor is registered. Almost always a missing `addExecutor`. Its own type, so it never compares equal to `noResult`, and identity-compared across the isolate port. A handler that answers `null` arrives as `null`, not as this. |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `execute` | `Object execute(Object command)` | Executes `command` and returns its result, or `noResult` if this executor cannot handle it. Called in both creator and worker isolates. |

### TomCommand

Abstract base class for self-executing commands sent to worker isolates. When a
command is received, its `execute` method is called automatically.

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `execute` | `Future<Object?> execute()` | Executes this command and returns the result; override to implement the command's logic. The default answers `null`, which reaches the caller as `null` in either direction. |

### TomWorkerContext

Configuration context for initializing worker isolates, holding environment
configuration and providing hooks for custom isolate- and worker-level
initialization.

#### Constructors

```dart
TomWorkerContext(
  TomEnvironment tomEnvironment,
  TomPlatform tomPlatform,
  List<String> args,
  String namePrefix,
)
```

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `tomEnvironment` | `TomEnvironment` | The environment configuration (development, staging, production) (final). |
| `tomPlatform` | `TomPlatform` | The platform the application is running on (final). Carried data, not a target switch: the module never reads it, and copies it into the isolate so an `initializeIsolate` override can, since a spawned isolate starts with none of the creator's `TomRuntime` configuration. The constants come from the runtime module and cover the whole framework, so `platformWeb` is accepted and stored faithfully even though isolate pooling itself is native-only. |
| `args` | `List<String>` | Command-line arguments passed to the worker (final). |
| `namePrefix` | `String` | Prefix for naming worker isolates; `spawn` appends a zero-based three-digit counter, so `"W"` names the first worker `W000` and the second `W001`. Required, with no default (final). |

All four are fixed at construction: a context is read when a worker is spawned,
so a later change could not reach a worker that is already running.

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `initializeIsolate` | `Future<void> initializeIsolate()` | Called in a static context inside the newly created isolate; override for isolate-level setup. Signal failure by throwing: the refusal reaches the caller of `spawn` as a `TomWorkerException` keyed `isolate.initialize_isolate_failed.spawn`, and the half-started isolate is torn down. |
| `initializeWorker` | `Future<void> initializeWorker(TomWorker worker)` | Called on the newly created `TomWorker`; override to configure the worker (e.g. register executors). Signal failure by throwing: the throw propagates out of `spawn` and the isolate is torn down. |

### TomWorker

Manages communication with a worker isolate: spawning it and handling
bidirectional command/response messaging with the main isolate.

#### Static Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `workerCount` | `int` (getter) | Read-only count of workers created in this isolate; used to generate unique worker names. |
| `isMainIsolate` | `bool` (getter) | Read-only: whether the current code runs in the main isolate; flips to `false` inside a worker isolate. The flag is load-bearing — the back-channel and the server-side caches branch on it — so it cannot be assigned; tests use `simulateWorkerIsolate` / `resetIsMainIsolate`. |
| `readyMessage` | `String` | Message a worker sends when it is ready to accept commands (`"--- ready ---"`). |
| `executors` | `List<TomExecutor>` (getter) | Read-only, live view of the executors registered to handle incoming commands, tried in order. Register through `addExecutor` / `removeExecutor` / `clearExecutors`; the view itself throws `UnsupportedError` on mutation. |

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `isReady` | `bool` | Whether this worker is ready to accept commands. |
| `isClosed` | `bool` | Whether this worker has been closed (getter). |
| `isolate` | `Isolate` | The underlying Dart `Isolate` instance (final). |
| `name` | `String` | The debug name the isolate was spawned with, e.g. `"W000"` (final). Use this rather than `isolate.debugName`, which is only populated inside the isolate and reads `null` on this side. |

#### Static Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `spawn` | `static Future<TomWorker> spawn(void Function(TomWorkerContext) initializer, TomWorkerContext workerContext, {Duration readyTimeout = const Duration(seconds: 30)})` | Primary factory: spawns a worker isolate, sets up ports, runs initialization, and completes when the worker is ready. The startup is supervised, so a worker that cannot become ready fails the future instead of stalling it: an isolate that dies first is reported as soon as its exit is seen (`isolate.died_before_ready.spawn`), and one that stays alive but silent is given up on when `readyTimeout` expires (`isolate.ready_timeout.spawn`). Either way the isolate is killed, since a failed spawn hands back no `TomWorker` to close it with. `readyTimeout` bounds the whole startup — the isolate's first message plus both initialization hooks — and must be positive (`isolate.invalid_ready_timeout.spawn`). |
| `resetWorkerCount` | `@visibleForTesting static void resetWorkerCount()` | Rewinds the worker-name counter. Test-only — rewinding it in production hands two live workers the same name. |
| `addExecutor` | `static void addExecutor(TomExecutor executor)` | Registers `executor` at the end of the dispatch chain. |
| `removeExecutor` | `static bool removeExecutor(TomExecutor executor)` | Removes the first registration of `executor`; returns `false` if it was not registered. |
| `clearExecutors` | `static void clearExecutors()` | Removes every registered executor. |
| `simulateWorkerIsolate` | `@visibleForTesting static void simulateWorkerIsolate()` | Marks the current isolate as a worker. Test-only seam for code that branches on `isMainIsolate` without spawning a real isolate; production reaches this state through `startRemoteIsolate`. |
| `resetIsMainIsolate` | `@visibleForTesting static void resetIsMainIsolate()` | Restores the creator-side marking after `simulateWorkerIsolate`. Test-only — the real transition is one-way. |
| `startRemoteIsolate` | `static void startRemoteIsolate(TomWorkerContext context)` | Isolate entry point passed to `spawn`; wires up communication channels and runs the context's isolate initialization. Throws `TomWorkerException` if the context's SendPort is null. |
| `canSendToCreator` | `static bool canSendToCreator()` | Returns `true` only inside a worker isolate, where a backchannel to the creator exists. |
| `sendToCreator` | `static void sendToCreator(Object o)` | Fire-and-forget send of `o` to the creator isolate. Throws `TomWorkerException` if called from the main isolate. |
| `executeInCreator` | `static Future<Object?> executeInCreator(Object command)` | Executes `command` in the creator isolate and awaits its result, or `TomExecutor.notHandled` when nothing there handled it — no creator-side executor is registered, or all of them declined. Every command is answered, so the future always resolves; compare with `identical(result, TomExecutor.notHandled)` to recognise the case. A creator result of `null` arrives as `null`, as it does in the worker-bound direction. A command that throws on the creator side rethrows here, with the original exception object, so a failure is never mistaken for a result; an exception that cannot cross the port arrives as a `RemoteError` built from its `toString()`. Throws `TomWorkerException` if called from the main isolate. |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `isBusy` | `bool isBusy()` | Returns `true` if this worker has pending requests. |
| `executeCommand` | `Future<Object?> executeCommand(Object command)` | Sends `command` to the worker isolate and awaits its result, or `TomExecutor.notHandled` when nothing there handled it. Every command is answered, so the future always resolves. A result of `null` — from a `TomCommand.execute` or from an executor — arrives as `null`, and a result of the string `"null"` arrives as that string. A command that throws inside the worker rethrows here, with the original exception object, so it can be caught by type; an exception that cannot cross the port arrives as a `RemoteError` built from its `toString()`. Throws `TomWorkerException` (`isolate.worker_closed.execute_after_close`) if the worker is closed — the same fail-fast `TomWorkerPool.execute` gives one layer up, rather than a dispatch nothing will answer. |
| `sendExecutorToIsolate` | `void sendExecutorToIsolate(TomExecutor te)` | Sends an executor to the worker isolate, adding it to the worker's executor list. One-way — there is no acknowledgement. Throws `TomWorkerException` (`isolate.worker_closed.send_executor_after_close`) if the worker is closed, rather than dropping the executor on a shutting-down port. |
| `superviseExit` | `void superviseExit(void Function() onDeath)` | Registers a one-shot death callback via `Isolate.addOnExitListener`. On an unexpected exit, every in-flight request is failed with `TomWorkerDiedException` before `onDeath` runs. Idempotent; a no-op once closed. An orderly `close` does not trigger it. This is the whole death-detection mechanism — `TomWorkerPool` just calls it per worker and respawns from the callback — so a standalone worker gets the same protection by registering it directly. Nothing is respawned for you; that is the callback's job. |
| `ping` | `Future<bool> ping(Duration timeout)` | Liveness probe; `true` if the worker answered within `timeout`, `false` otherwise. Answered before any command or executor dispatch, so asynchronous in-flight work does not delay it — but a command occupying the isolate *synchronously* does, and this returns `false` for a healthy worker that is merely busy computing. No `isBusy` check is made; pool supervision probes only idle workers for exactly that reason. A timed-out probe abandons its request slot so a late answer is discarded. Never kills the isolate. |
| `killUnresponsive` | `void killUnresponsive()` | Force-kills the isolate at `Isolate.immediate` priority, routing it through the same death/respawn path as a crash. |
| `close` | `void close()` | Closes this worker: tears down exit supervision first (so the shutdown is not read as a death), sends the isolate a shutdown signal, and closes the response port once the last in-flight request resolves. Afterwards `executeCommand` and `sendExecutorToIsolate` throw; commands accepted *before* the close still resolve. Idempotent. |

### TomWorkerPool

Manages a pool of worker isolates for parallel task execution, distributing
commands across workers and queuing requests when all are busy. Liveness
supervision is available but **off by default**.

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `isClosed` | `bool` (getter) | Whether `close` has been called, mirroring `TomWorker.isClosed`. A closed pool refuses `execute` with `isolate.pool_closed.execute_after_close`, so this is how a caller decides whether to dispatch without dispatching to find out. `workerCount` does not answer it: that reads zero after `close` but also reads zero for a supervised pool whose workers have all died and whose replacements have not yet spawned. |
| `isSupervised` | `bool` (getter) | Whether liveness supervision is enabled (i.e. a `healthCheckInterval` was supplied). |
| `workerCount` | `int` (getter) | Number of live workers currently registered. Drops when one dies and returns to the pool size once the replacement is ready. |
| `isRespawnExhausted` | `bool` (getter) | Whether the pool has stopped replacing workers that die: either the respawn budget was spent, or a replacement spawn failed and left the pool empty — nothing would try again, since only a death triggers a respawn and a pool with no workers can have none. It keeps serving on whatever workers remain; once none do, `execute` refuses instead of parking. |

#### Static Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `withSize` | `static Future<TomWorkerPool> withSize(int size, TomWorkerContext context, {Duration? healthCheckInterval, Duration healthCheckTimeout = const Duration(seconds: 5), Duration readyTimeout = const Duration(seconds: 30), int respawnLimit = 10, Duration respawnWindow = const Duration(minutes: 1)})` | Creates a pool of `size` workers, each spawned with `context`, completing when all workers are ready. The spawns run **together**, so construction costs about one spawn rather than `size` of them — which matters because every spawn awaits the context's `initializeWorker`, the documented place to open a resource. If any spawn fails, the workers that did come up are closed before the error is rethrown, so a failed construction leaves no isolate running. The context is retained so dead workers can be respawned. A non-null `healthCheckInterval` enables liveness supervision; `healthCheckTimeout` bounds how long a probed idle worker has to answer. `readyTimeout` is forwarded to `TomWorker.spawn` for every worker the pool creates, replacements included — the pool performs all of its callers' spawns, so a bound it did not forward would be one nobody could set. Throws `TomWorkerException` for arguments that would produce a pool unable to do useful work: `size` below 1 (`isolate.invalid_pool_size.with_size`, and the exception carries the rejected `size`), or — when supervision is enabled — a non-positive `healthCheckInterval` (`isolate.invalid_health_check_interval.with_size`) or `healthCheckTimeout` (`isolate.invalid_health_check_timeout.with_size`). `respawnLimit` and `respawnWindow` bound how many replacements supervision may spawn in a rolling window before it gives up (see `isRespawnExhausted`); a limit below 1 is `isolate.invalid_respawn_limit.with_size` and a non-positive window is `isolate.invalid_respawn_window.with_size`. All four are validated only when `healthCheckInterval` is non-null, since an unsupervised caller never chose them and nothing replaces a dead worker without supervision. |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `execute` | `Future<Object?> execute(Object command)` | Executes `command` on an available worker. When all are busy the caller is parked in an arrival-ordered queue and the next worker released is handed to it directly — no polling, and first-come, first-served. The worker is passed on in a `finally`, so a throwing command does not leak it and a worker closed meanwhile is not re-used. Throws `TomWorkerException` (`isolate.pool_closed.execute_after_close`) if the pool is closed — both when it was already closed on entry and when it closes while this call is still waiting, since `close` completes every parked caller with that error. Throws `isolate.respawn_exhausted.execute_without_workers` when the pool has stopped replacing dead workers and has none left, rather than parking a caller for a worker that cannot arrive; a caller already parked when that happens is failed with the same error. |
| `close` | `void close()` | Cancels the supervision timer, shuts down every worker via `TomWorker.close`, and empties the pool, so `workerCount` reads zero afterwards; the pool must not be reused. Idempotent. |

#### Liveness supervision

Supervision is opt-in — it costs a timer, a raw port per worker, and a periodic
round trip per idle worker, so a pool running trusted, short-lived work does not
pay for it. When `healthCheckInterval` is supplied, two independent mechanisms
run:

1. **Exit detection** per worker, via `TomWorker.superviseExit`. This is the
   primary signal: it fires for every way an isolate can terminate, including
   the cases a request/response probe cannot observe once a command is hung.
   Each in-flight command is failed with `TomWorkerDiedException` and the pool
   respawns a replacement. Note the division of labour — the failing is
   `TomWorker`'s, and is available on a bare worker by calling `superviseExit`
   directly; only the respawn is the pool's contribution.
2. **Periodic pings of idle workers only**, to catch hangs that emit no exit
   signal. The ping is answered at the top of the worker's message handler,
   before any command or executor dispatch, so it does *not* queue behind
   in-flight work — a worker running asynchronous work answers it immediately.
   Busy workers are skipped because **synchronous** work blocks the isolate's
   event loop: a tight compute loop, the workload this module exists for, would
   leave the probe unread past `healthCheckTimeout` and force-kill a worker
   that is healthy and computing. A busy worker that genuinely crashes is
   covered by mechanism 1 regardless. Each probed worker is reserved out of the
   free list for the duration of its ping, and `execute` returns a worker to
   that list only after its command resolves, so a probe never races a running
   command — `healthCheckTimeout` bounds a round trip to an idle isolate, not
   the runtime of any command. A worker that misses it is force-killed, routing
   it through mechanism 1.

A failed in-flight command is deliberately **not** re-dispatched.

### TomTenantScopedCommand

A `TomCommand` that runs `inner` inside `tenantId`'s context (`TomTenantContext`, `context` module) — wherever it
executes, including a worker isolate the command is copied into, where the zone
does not follow. The scheduler (`scheduling`) wraps the body of every run of a tenant in one.

- **Extends:** `TomCommand`

#### Constructors

```dart
TomTenantScopedCommand(String tenantId, TomCommand inner)
```

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `tenantId` | `String` | The tenant the command runs for (final). |
| `inner` | `TomCommand` | The work (final). |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `execute` | `Future<Object?> execute()` | *(override)* Runs `inner.execute()` inside `TomTenantContext.run(tenantId, …)`. |

### TomCommandDispatcher

The part of `TomWorkerPool` a consumer that only dispatches needs: send a
command to run in another isolate, await its answer, and release the dispatcher.
`TomWorkerPool` implements it. Depending on it rather than on the pool says what
a consumer uses, and lets a test substitute a dispatcher that records what it
was given — the pool's constructor is private.

- **Kind:** `abstract interface class`

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `execute` | `Future<Object?> execute(Object command)` | Runs `command` in another isolate and answers its result. |
| `close` | `void close()` | Releases the dispatcher; a command sent afterwards is refused. |

### TomCreatorChannel

The one-way channel from a worker isolate back to the isolate that created it.
`TomCreatorChannel.current` is the channel `TomWorker` holds for the running
isolate — open in a worker, closed in the main isolate — so a consumer that takes
a channel defaulting to `current` can be handed an open one by a test.

- **Kind:** `abstract interface class`

#### Static Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `current` | `TomCreatorChannel` (const) | The running isolate's back-channel, backed by `TomWorker.canSendToCreator` and `TomWorker.sendToCreator`. |

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `isOpen` | `bool` (getter) | Whether `send` can reach the creator. |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `send` | `void send(Object message)` | Sends `message` to the creator, fire-and-forget. Throws `TomWorkerException` when the channel is not open. |

## Global Functions and Constants

None — this module exposes no top-level functions or constants.
