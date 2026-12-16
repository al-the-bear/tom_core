# shutdown_cleanup

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and internal (`publish_to: none`).

Orderly teardown. `TomShutdownCleanup` collects disposables, closables, and OS
signal handlers and runs them when the process shuts down, so resources
(connections, isolates, files) are released deterministically.

Two files. `tom_shutdown_cleanup.dart` holds what a component declares —
`TomDisposable`, `TomClosable`, `TomCloseAdaptor` — and is exported by the
platform-neutral barrel, so a component that also runs on the web can declare
what it holds. `tom_shutdown_cleanup_io.dart` holds the coordinator, which
watches operating-system signals (`dart:io`'s `ProcessSignal`), and is exported
by `tom_core_kernel_io.dart` only.

## Key types

| Type | Responsibility |
| ---- | -------------- |
| `TomShutdownCleanup` | Registry of cleanup actions; runs registered closables/disposables/signal handlers on shutdown. (`tom_core_kernel_io.dart`) |
| `TomDisposable` | Contract for objects with a `dispose()` lifecycle. |
| `TomClosable` | Contract for objects with a `close()` lifecycle. |
| `TomCloseAdaptor` | Adapts a close-style method into a `TomClosable`, via the global `tomReflector` — so the target's class must carry `@tomReflector`. |
| `TomCloseAdaptorException` | The keyed failure of the adaptor's constructor: no callable method, or one with a required parameter. |
| `tomShutdownCleanup` | The shared global `TomShutdownCleanup` instance. (`tom_core_kernel_io.dart`) |
| `TomSignalHandler` | Typedef for an OS-signal callback. (`tom_core_kernel_io.dart`) |
| `TomShutdownUnregister` | What each registration returns: the call that takes it back. (`tom_core_kernel_io.dart`) |

## Quick start

```dart complete
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_kernel/tom_core_kernel_io.dart';

class CacheService implements TomClosable {
  final IOSink _journal;
  CacheService(this._journal);

  // Awaited: the journal has flushed before the next closable is called.
  @override
  Future<void> close() async {
    _journal.writeln('cache flushed');
    await _journal.flush();
  }
}

void main() {
  // Register resources on the shared instance; they run in registration
  // order when a shutdown signal arrives. Listening for SIGHUP and SIGINT
  // is already active — the instance arms it on construction — so this
  // registration is the entire setup.
  tomShutdownCleanup.addClosable(CacheService(stderr));
}
```

Handlers, `close()` and `dispose()` may all be asynchronous: each is awaited
before the next runs, and each phase has `phaseTimeout` — ten seconds by
default — before it is abandoned. See
[Asynchronous teardown](../../../../doc/shutdown_cleanup/shutdown_cleanup.md#asynchronous-teardown).

---

Part of [`tom_core_kernel`](../../../../README.md) — see the package README for
installation, the full module map, and ecosystem context.
