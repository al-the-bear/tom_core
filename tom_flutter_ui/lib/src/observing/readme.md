# observing

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and internal (`publish_to: none`).

The bridge from the kernel observation model to Flutter. These let a kernel
`TomObservable` drive a Flutter rebuild: a subtree of Tom widgets that follows
the observables in its `params` and the resource context (`TomObserving`), a
builder bound to one observable (`TomObservingWidget`), or an adaptor to
Flutter's `ValueListenable` contract (`TomValueListenableObserver`).
`TomObsText`, in `widgets/`, is a `TomText` built inside a `TomObserving`.

## Key types

| Type | Responsibility |
| ---- | -------------- |
| `TomObserving` | A `StatefulWidget` whose `builder` constructs Tom widgets; it follows every `TomObservable` in their `params` (top level, inside plain maps and lists; a `TomClass`, `TomList` or `TomMap` as a whole), every entry of `observe`, and `TomTextResourceProvider.appResourcesRevision` (a language or time-zone switch), and builds again when one changes. The builder runs in the scope current when the widget was constructed; the followed set is renewed after every build and released on dispose. |
| `TomObservingWidget<T extends TomObservable>` | A `StatefulWidget` that registers as a `TomObserver` on its `subState` and re-invokes its `builder` on every notification. An optional `child` is built **once** by the parent and handed to the builder on every rebuild — the hoisting escape hatch `ValueListenableBuilder` and `AnimatedBuilder` also provide, for the part of a subtree that does not depend on the observable. Takes a `key`, which is how a caller chooses between migrating the registration (same key) and starting over with a fresh `State` (different key). |
| `TomObservingWidgetState<T>` | The backing `State` that holds the observer registration. |
| `TomValueListenableObserver<T extends TomObservable>` | Adapts a `TomObservable` to `ValueListenable<T>` so it can feed a `ValueListenableBuilder`/`AnimatedBuilder`. A real multicast `Listenable`: `addListener` appends and `removeListener` removes the callback it is given, so one adaptor serves any number of consumers. **Subscribes in its constructor**, so an adaptor held beyond one build must be ended with `dispose()` — `removeListener` unregisters one listener and leaves the kernel registration in place. Bound to one observable for life (`observable` is `final`); `value` is the reader. |

## Quick start

```dart
import 'package:flutter/material.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

Widget build(BuildContext context) {
  final showForm = TomBool(false);

  // Rebuilds whenever `showForm` notifies its observers.
  return TomObservingWidget<TomBool>(
    subState: showForm,
    builder: (s, _) => ~s ? const Text('form') : const SizedBox.shrink(),
  );

  // elsewhere: showForm | true;  // the widget rebuilds
}
```

A subtree of Tom widgets follows its `params` without naming the observables:

```dart
TomObserving(
  builder: (context) => Column(children: [
    TomText(tomId: 'orderTitleText', params: {'order': order}), // a TomClass
    TomObsText(tomId: 'cartCountText', params: {'count': cart.count}),
  ]),
);
```

## Hoisting the part that does not change

```dart
TomObservingWidget<TomInt>(
  subState: progress,
  child: const ExpensiveChart(),      // built once
  builder: (value, child) => Column(
    children: [Text('${~value}%'), child!],
  ),
);
```

The same widget instance travels through every rebuild — `child` is built in the
parent's `build`, untouched by this widget's `setState` — and Flutter skips
rebuilding a child whose widget is identical to the one already there. So what
is saved is the subtree's element rebuild, not merely a closure call. `builder`'s
second parameter is nullable because `child` is optional.

---

Part of [`tom_flutter_ui`](../../../README.md) — see the package README for
installation, the full module map, and ecosystem context.
