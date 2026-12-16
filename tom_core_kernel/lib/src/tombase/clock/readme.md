# clock

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and internal (`publish_to: none`).

The clock a test installation controls. Every framework read of the current
time goes through tom_basics' `TomClock.current` — token issue and expiry,
second-factor codes, lockout and rate-limit windows, cache lifetimes, the
scheduler's windows, audit time stamps — and real time passing (timeouts, lock
staleness, spans) through `TomClock.system`. This module is the clock to put in
`TomClock.current` where a test must move the time: `TomControllableClock`. It
answers the actual time unless its setting store holds a setting, and honours
the store only where the installation enables test support. The clock file,
`TomFileClockSettingStore`, is in `tom_core_kernel_io.dart`.

## Key types

| Type | Responsibility |
| ---- | -------------- |
| `TomControllableClock` | A `TomClock` that can be set (frozen or running), advanced, frozen, resumed and reset; never back between resets; the actual time where test support is off, reporting a stored setting to `onIgnoredSetting` once |
| `TomClockSetting` | What the clock was set to: the time it answered (`at`), the actual time then (`setAt`), and whether it stands still (`frozen`); JSON for the clock file |
| `TomClockSettingStore` | Where the setting is kept: `read`, and `update` / `updateAsync` as one step |
| `TomMemoryClockSettingStore` | The setting in this isolate |
| `TomClockException` | `clock.error.not_enabled`, `clock.error.backwards`, `clock.error.asynchronous_store`, `clock.error.malformed_setting` |
| `TomFileClockSettingStore` | The clock file, shared by the nodes of a test installation (`tom_core_kernel_io.dart`) |

## Quick start

```dart complete
import 'package:tom_core_kernel/tom_core_kernel.dart';

void main() {
  final clock = TomControllableClock(enabled: true);
  TomClock.current = clock;
  clock.set(DateTime.utc(2030, 1, 1), frozen: true);
  clock.advance(const Duration(hours: 2));
  print(tomNow()); // 2030-01-01 02:00:00.000Z
  clock.reset();
  TomClock.reset();
}
```

The guide: [doc/clock/clock.md](../../../../doc/clock/clock.md).

Part of [`tom_core_kernel`](../../../../README.md) — see the package README for
installation, the full module map, and ecosystem context.
