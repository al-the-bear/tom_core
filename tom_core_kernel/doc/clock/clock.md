# Clock Module

The Clock module is the clock a test installation controls. Every framework
read of the current time goes through one clock, tom_basics' `TomClock.current`
(the system clock unless replaced); this module supplies the replacement a test
can set, freeze and advance — the same service in every build, honouring its
setting only where the installation enables test support.

## Table of Contents

- [Overview](#overview)
- [Quick Start](#quick-start)
- [Two clocks: what time it is, and real time passing](#two-clocks-what-time-it-is-and-real-time-passing)
- [TomControllableClock](#tomcontrollableclock)
  - [Set, advance, freeze, reset](#set-advance-freeze-reset)
  - [Never back between resets](#never-back-between-resets)
  - [Without test support](#without-test-support)
- [Where the setting is kept](#where-the-setting-is-kept)
  - [The clock file on several nodes](#the-clock-file-on-several-nodes)
- [Resolution through the bean locator](#resolution-through-the-bean-locator)
- [Running the jobs a move made due](#running-the-jobs-a-move-made-due)
- [Error keys](#error-keys)
- [Dependencies](#dependencies)

---

## Overview

| Type | Kind | Purpose |
| --- | --- | --- |
| `TomControllableClock` | class | A `TomClock` that can be set, advanced, frozen, resumed and reset; the actual time where test support is off. |
| `TomClockSetting` | class | What the clock was set to: `at`, `setAt`, `frozen`. |
| `TomClockSettingStore` | abstract class | Where the setting is kept: `read`, `update` and `updateAsync`. |
| `TomMemoryClockSettingStore` | class | The setting in this isolate. |
| `TomClockException` | class | Raised when the clock may not be set, would move back, or reads a setting it did not write. |
| `TomFileClockSettingStore` | class | The clock file (`tom_core_kernel_io.dart`). |

`TomClock`, `TomClock.current`, `TomClock.system`, `tomNow()` and
`tomSystemNow()` are tom_basics' and re-exported by the kernel barrel.

## Quick Start

```dart
import 'package:tom_core_kernel/tom_core_kernel.dart';

void main() {
  final clock = TomControllableClock(enabled: true);
  TomClock.current = clock;

  clock.set(DateTime.utc(2030, 1, 1, 9), frozen: true);
  clock.advance(const Duration(days: 1));
  print(tomNow()); // 2030-01-02 09:00:00.000Z — everywhere in the framework

  clock.reset(); // the actual time again
  TomClock.reset(); // the system clock again
}
```

## Two clocks: what time it is, and real time passing

The framework reads the time for two different questions, and they go to two
different clocks:

- **What time it is** — `TomClock.current`, `tomNow()`. A token's issue and
  expiry, a second-factor code and the attempt store, a lockout or rate-limit
  window, a cache lifetime, the scheduler's windows, an audit time stamp, a
  record's `createdAt`. These move when a test moves the clock.
- **Real time passing** — `TomClock.system`, `tomSystemNow()`. A timeout, a
  wait for a lock, a lease's life, the age of a file against its modification
  time, the duration of a span or a request, a circuit breaker's cool-down, the
  time stamps of tokens and callbacks from outside providers. These keep
  reading the operating system, so advancing the clock by a day does not make
  every lock look abandoned or every request look slow.

Timers keep their real-time cadence either way: a scheduler still ticks every
`tickInterval` of real time; only what it finds due moves with the clock.

No `lib/` file of tom_core_kernel_base, tom_core_kernel or tom_core_server
calls `DateTime.now` itself: the `clock` pattern of `buildkit :check`'s
`code.forbidden-patterns` holds that, and a line carrying `clock: ok` is exempt.

## TomControllableClock

```text
TomControllableClock({
  TomClockSettingStore? store,      // default: in memory
  bool enabled = false,             // test support
  void Function(TomClockSetting)? onIgnoredSetting,
  TomClock? actual,                 // default: TomClock.system
  Duration refreshEvery = const Duration(seconds: 1),
  Duration ignoredCheckEvery = const Duration(minutes: 1),
})
```

Without a setting in its store, the clock answers the actual time. With one, it
answers the setting's time: `at` for a frozen setting, `at` plus the actual time
passed since `setAt` for a running one.

### Set, advance, freeze, reset

| Method | Does |
| --- | --- |
| `set(at, frozen: …)` | The clock answers `at` — standing still, or running on from there. |
| `advance(by)` | Forward by `by`, frozen or running as it was; an unset clock is set running from the actual time plus `by`. |
| `freeze()` | Stops at the time it answers now. |
| `resume()` | Runs on from the time it answers now. |
| `reset()` | Removes the setting: the actual time again. |
| `setting`, `isSet` | The setting honoured now, and whether there is one. |

Each write goes to the store at once and is what this clock answers from then
on; another clock over the same store sees it at its next read.

Each change has an asynchronous form — `setAsync`, `advanceAsync`,
`freezeAsync`, `resumeAsync`, `resetAsync` — which writes through the store's
`updateAsync`. Over a store that writes synchronously (in memory, the clock
file) both forms do the same; a store that can only write asynchronously
refuses the synchronous ones (`clock.error.asynchronous_store`).

### Never back between resets

Once set, a setting earlier than the time the clock answers is refused
(`clock.error.backwards`), and so is a negative advance. The first setting after
a reset — or of a new clock — may name any time, a past fixture date too: it
starts the clock there. A running setting does
not go back either when the actual time is corrected backwards: the clock holds
the latest time it answered. `reset` is the one move back there is.

### Without test support

`enabled` is the installation's test-support switch (in a server,
`testSupport`). Where it is off, the clock answers the actual time whatever the
store holds, and `set`, `advance`, `freeze`, `resume` and `reset` throw
`clock.error.not_enabled`. It still looks into its store every
`ignoredCheckEvery`, and a setting it finds goes to `onIgnoredSetting` — once
per setting, so an alert raised there is raised once. tom_core_server's
`TomServerClock` raises an operations alert and an audit entry from it.

## Where the setting is kept

`TomClockSettingStore` has two synchronous operations, because a time read
cannot wait: `read()` returns the setting or `null`, and `update(change)`
replaces it by what `change` makes of the current one, as one step.
`updateAsync(change)` does the same and may wait; by default it calls `update`.
A store over a remote service — tom_core_server's object store
`TomObjectClockSettingStore` — answers `read()` from the setting it last read,
refreshes that in the background, and writes only through `updateAsync`.

A clock reads its store at most once per `refreshEvery` (one second by
default); a write on the clock itself takes effect at once.

### The clock file on several nodes

`TomFileClockSettingStore(path)` keeps the setting in a JSON file:

```json
{"at":"2030-01-02T09:00:00.000Z","setAt":"2026-12-16T11:00:00.000Z","frozen":true}
```

No file means no setting. A write holds the file's guard (`tomWithFileLock`)
across its read and its write, so two nodes advancing at once both advance,
and replaces the file whole, so a reader never sees half a setting.

Every node of a test installation whose clock reads the same file answers the
same time, within `refreshEvery`: put the file on a volume all nodes mount. A
set or advance may be made on any node. The jobs a move makes due run once on
the cluster: see [Running the jobs a move made due](#running-the-jobs-a-move-made-due).

## Resolution through the bean locator

A clock registered under `TomClock` in the bean locator —
`TomBean.overrideWithType<TomClock>(clock)`, or a `@TomComponent(TomClock)`
found by `initializeBeanContext()` — becomes `TomClock.current`; a discovery
pass without one binds the clock in use under `TomClock`, so
`TomBean<TomClock>()` resolves the system clock by default.
`TomBean.resetBeanContext()` takes back a clock the bean locator installed.

`TomClock.current` can also be set directly, at any time: the next time read
anywhere sees the new clock. It is one per isolate.

## Running the jobs a move made due

`TomScheduler.runDue()` plans and dispatches every job due up to the clock's
time — read once, when it is called — and returns when they have run, with
each run as the store records it after its attempt: `state` `succeeded`,
`failed`, or `pending` with `lastError` for a retry not yet due. It repeats
pass and drain until a pass dispatches nothing more, so a retry that falls due
runs too. See [scheduling](../scheduling/scheduling.md).

On several nodes sharing a job store and a lease lock, each run executes once
whichever nodes call `runDue`: a node claims a run in the store and takes its
lease before it runs it.

## Error keys

| Key | Raised when |
| --- | --- |
| `clock.error.not_enabled` | A clock whose installation does not enable test support is set, advanced, frozen, resumed or reset. |
| `clock.error.backwards` | A setting before the time the clock answers, or a negative advance. |
| `clock.error.asynchronous_store` | A synchronous `set`, `advance`, `freeze`, `resume` or `reset` on a clock whose store writes only asynchronously; use the `...Async` form. |
| `clock.error.malformed_setting` | A stored setting that is not one a `TomControllableClock` writes. A time read does not throw it: the clock keeps the setting it last read and logs a warning. |

## Dependencies

| Dependency | Kind | Imported by | For |
| --- | --- | --- | --- |
| `dart:convert` | dart | `file_clock_setting_store.dart` | `jsonEncode`, `jsonDecode` — the clock file |
| `dart:io` | dart | `file_clock_setting_store.dart` | `File` — the clock file; why that file is exported by `tom_core_kernel_io.dart` |
| `tom_basics` | package | `controllable_clock.dart` | `TomClock`, the clock the module implements, and `tomLog` for a setting that cannot be read |
| [little_things](../little_things/little_things.md) | module | `controllable_clock.dart`, `file_clock_setting_store.dart` | `TomException`, the base of `TomClockException` (`exception_base.dart`); `tomWriteFileAtomically` (`atomic_file.dart`) and `tomWithFileLock` (`file_mutex.dart`) for the clock file |
