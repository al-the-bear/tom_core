# Tom Core Kernel API Reference: Clock Module

The clock a test installation controls: a `TomClock` that answers the actual
time unless its setting store holds a setting, honoured only where the
installation enables test support.

For the two clocks the framework reads, the clock file on several nodes and
`TomScheduler.runDue`, see [clock.md](../clock/clock.md).

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomControllableClock](#tomcontrollableclock)
  - [TomClockSetting](#tomclocksetting)
  - [TomClockSettingStore](#tomclocksettingstore)
  - [TomMemoryClockSettingStore](#tommemoryclocksettingstore)
  - [TomFileClockSettingStore](#tomfileclocksettingstore)
  - [TomClockException](#tomclockexception)
- [Global Functions and Constants](#global-functions-and-constants)

## Overview

Sources: `lib/src/tombase/clock/controllable_clock.dart` (exported by the
barrel) and `lib/src/tombase/clock/file_clock_setting_store.dart`
(`TomFileClockSettingStore`, exported by the `tom_core_kernel_io` library).

`TomClock` (with `TomClock.current`, `TomClock.system`, `tomNow`,
`tomSystemNow`) is tom_basics' and re-exported.

## Class Hierarchy

```text
TomClock                       (tom_basics, abstract)
    └── TomControllableClock   (extends)
TomClockSettingStore           (abstract)
    ├── TomMemoryClockSettingStore
    └── TomFileClockSettingStore
TomClockSetting
TomException
    └── TomClockException
```

## Classes

### TomControllableClock

A `TomClock` a test installation can set, freeze and advance; the actual time
where test support is off.

- **Extends:** `TomClock`

#### Constructors

```dart
TomControllableClock({
  TomClockSettingStore? store,
  bool enabled = false,
  void Function(TomClockSetting setting)? onIgnoredSetting,
  TomClock? actual,
  Duration refreshEvery = const Duration(seconds: 1),
  Duration ignoredCheckEvery = const Duration(minutes: 1),
})
```

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `store` | `TomClockSettingStore` | Where the setting is kept (default: in memory). |
| `enabled` | `bool` | Whether the installation enables test support: only then is a setting honoured and may the clock be changed. |
| `onIgnoredSetting` | `void Function(TomClockSetting)?` | Told about a setting found in the store of a clock that is not `enabled`, once per setting. |
| `actual` | `TomClock` | The actual time (default `TomClock.system`). |
| `refreshEvery` | `Duration` | How long a setting read from the store is used before it is read again. |
| `ignoredCheckEvery` | `Duration` | How often a clock that is not `enabled` looks for a setting to report. |
| `setting` | `TomClockSetting?` | *(getter)* The setting honoured now; `null` when the clock answers the actual time. |
| `isSet` | `bool` | *(getter)* Whether the clock answers a time other than the actual one. |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `now` | `DateTime now()` | *(override)* The setting's time, or the actual time; UTC; never back between resets. |
| `set` | `TomClockSetting set(DateTime at, {bool frozen = false})` | Sets the clock to `at`, frozen or running. The first setting after a reset may name any time; once set, `clock.error.backwards` before the time it answers. `clock.error.not_enabled` without test support. |
| `advance` | `TomClockSetting advance(Duration by)` | Forward by `by`, frozen or running as it was. Throws `clock.error.backwards` for a negative `by`. |
| `freeze` | `TomClockSetting freeze()` | Stops at the time it answers now. |
| `resume` | `TomClockSetting resume()` | Runs on from the time it answers now. |
| `reset` | `void reset()` | Removes the setting: the actual time again. |
| `setAsync` | `Future<TomClockSetting> setAsync(DateTime at, {bool frozen = false})` | `set` through the store's `updateAsync`. |
| `advanceAsync` | `Future<TomClockSetting> advanceAsync(Duration by)` | `advance` through the store's `updateAsync`. |
| `freezeAsync` | `Future<TomClockSetting> freezeAsync()` | `freeze` through the store's `updateAsync`. |
| `resumeAsync` | `Future<TomClockSetting> resumeAsync()` | `resume` through the store's `updateAsync`. |
| `resetAsync` | `Future<void> resetAsync()` | `reset` through the store's `updateAsync`. |

### TomClockSetting

What a `TomControllableClock` has been set to.

#### Constructors

```dart
TomClockSetting({
  required DateTime at,
  required DateTime setAt,
  required bool frozen,
})
factory TomClockSetting.fromJson(Object? json)
```

`fromJson` throws `TomClockException` (`clock.error.malformed_setting`) for
anything `toJson` did not write.

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `at` | `DateTime` | The time the clock answered when it was set, UTC. |
| `setAt` | `DateTime` | The actual time when it was set, UTC. |
| `frozen` | `bool` | Whether the clock stands still at `at`. |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `timeAt` | `DateTime timeAt(DateTime actual)` | The time the setting answers when the actual time is `actual`. |
| `toJson` | `Map<String, Object> toJson()` | `at`, `setAt` (ISO 8601), `frozen`. |

### TomClockSettingStore

Where a `TomControllableClock` keeps its setting. `read` and `update` are
synchronous; `updateAsync` may wait.

- **Extended by:** `TomMemoryClockSettingStore`, `TomFileClockSettingStore`

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `read` | `TomClockSetting? read()` | The setting stored, or `null`. |
| `update` | `TomClockSetting? update(TomClockSetting? Function(TomClockSetting? current) change)` | Replaces the setting by what `change` makes of it (`null` removes it), as one step; returns what was stored. A store that writes only asynchronously throws `clock.error.asynchronous_store`. |
| `updateAsync` | `Future<TomClockSetting?> updateAsync(TomClockSetting? Function(TomClockSetting? current) change)` | The same, possibly waiting; by default `update`. |

### TomMemoryClockSettingStore

The setting in this isolate.

- **Extends:** `TomClockSettingStore`

#### Constructors

```dart
TomMemoryClockSettingStore()
```

### TomFileClockSettingStore

The clock file. A write holds the file's guard across its read and its write
and replaces the file whole; no file means no setting. Exported by
`package:tom_core_kernel/tom_core_kernel_io.dart`.

- **Extends:** `TomClockSettingStore`

#### Constructors

```dart
TomFileClockSettingStore(String path)
```

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `file` | `File` | The clock file. |

### TomClockException

A failure of a `TomControllableClock`: `clock.error.not_enabled`,
`clock.error.backwards`, `clock.error.asynchronous_store`,
`clock.error.malformed_setting`.

- **Extends:** `TomException`

#### Constructors

```dart
TomClockException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  Object? rootException,
})

TomClockException.asynchronousStore(String store)
```

`asynchronousStore` is `clock.error.asynchronous_store`, what a store that
writes only asynchronously throws from `update`; `store` names where the
setting is kept.

## Global Functions and Constants

The module declares none. `tomNow()` and `tomSystemNow()`, the function forms
of `TomClock.current` and `TomClock.system`, are tom_basics'.
