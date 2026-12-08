# Observing Module

Bridges the kernel observation model (`TomObservable` / `TomObserver`) to
Flutter's rebuild and listenable machinery. It lets observable kernel state
drive widget rebuilds directly, without `ChangeNotifier`/`ValueNotifier`
plumbing: a subtree of Tom widgets follows the observables in its `params`
(`TomObserving`, and `TomObsText` for a single text), a builder follows one
observable (`TomObservingWidget`), and any `ValueListenable` consumer can read
one (`TomValueListenableObserver`).

## Table of Contents

- [Overview](#overview)
- [Quick Start](#quick-start)
- [Core Components](#core-components)
- [Lifecycle and Limitations](#lifecycle-and-limitations)
- [Dependencies](#dependencies)

---

## Overview

| Type | Kind | Purpose |
| ---- | ---- | ------- |
| `TomObserving` | class | A `StatefulWidget` whose builder's Tom widgets follow the observables in their `params`, its `observe` list and the resource context. |
| `TomObservingWidget` | class | A `StatefulWidget` that rebuilds its subtree whenever the bound `TomObservable` notifies. |
| `TomObservingWidgetState` | class | `State` managing the observer lifecycle. |
| `TomValueListenableObserver` | class | Adapts a `TomObservable` to Flutter's `ValueListenable`; implements `TomObserver<T>` and `ValueListenable<T>`. |

`TomObsText` (`widgets/`) is a `TomText` that follows its own `params`, built
on `TomObserving`. All of them adapt the kernel observation primitives:

- A [`TomObservable`](../../tom_core_kernel/doc/observable/observable.md) is read
  with `~`, set with `|`, and notifies its observers on change.
- A `TomObserver<T>` receives `void onNotify(T observable)` callbacks.

## Quick Start

Show a text that follows the observables it is given:

```dart
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

final count = TomInt(1);

TomObsText(tomId: 'resultsText', params: {'count': count});

count | 3; // the text is read again: "3 results"
```

Make a subtree of Tom widgets follow their model:

```dart
TomObserving(
  builder: (context) => Column(children: [
    TomText(tomId: 'greetingText', params: {'name': customer.name}),
    TomText(tomId: 'itemText', params: {'item': item}), // a TomClass
  ]),
);
```

Rebuild a widget when one observable changes:

```dart

final showForm = TomBool(false);

TomObservingWidget<TomBool>(
  subState: showForm,
  builder: (state, _) =>
      ~state ? const FormPanel() : const SizedBox.shrink(),
);

showForm | true; // the widget rebuilds and shows FormPanel
```

Feed an observable into any `ValueListenable` consumer:

```dart
final error = TomString('');
final adaptor = TomValueListenableObserver<TomString>(error);

ValueListenableBuilder<TomString>(
  valueListenable: adaptor,
  builder: (context, value, _) => Text(~value),
);

error | 'Boom'; // the builder rebuilds with "Boom"
```

## Core Components

### `TomObservingWidget<T extends TomObservable>`

A `StatefulWidget` whose state registers as a `TomObserver` on `subState`. On
every notification it calls `setState`, re-invoking `builder` with the (current)
observable. The builder receives the observable itself, so read its value with
`~state` inside the closure.

There is no equality check before a rebuild, as there is none in
`ValueListenableBuilder`: the filter belongs at the source. A `TomObject`
notifies only when its value changes, so the rebuilds that remain are those of
a builder that renders less than the observable carries — a threshold over a
number, or one field of a `TomClass`. That builder still re-runs; its output is
diffed by Flutter like any other widget, and the part that cannot change is
hoisted through `child`.

| Parameter | Type | Meaning |
| --------- | ---- | ------- |
| `key` | `Key?` | Standard widget key — and the lever that selects between the two behaviours below |
| `subState` | `T` | The observable whose notifications drive the rebuild |
| `builder` | `Widget Function(T state, Widget? child)` | Builds the subtree from the current observable and the hoisted `child` |
| `child` | `Widget?` | A subtree built **once** and handed to `builder` on every rebuild, or `null` |

`builder` is a builder and is named like one: in Flutter, `child` names a
pre-built `Widget` slot and a `Widget Function` is a builder. The widget has
both, so the two names cannot be traded.

#### Hoisting a subtree that does not depend on the observable

`child` is the same escape hatch `ValueListenableBuilder` and `AnimatedBuilder`
provide, and it exists for the case this module is for: a form bound to a
high-frequency observable would otherwise repaint everything its builder returns
on every keystroke or frame.

```dart
TomObservingWidget<TomInt>(
  subState: progress,
  // Built once by the parent, however often `progress` ticks.
  child: const ExpensiveChart(),
  builder: (value, child) => Column(
    children: [Text('${~value}%'), child!],
  ),
);
```

What makes it work is that the *same widget instance* travels through every
rebuild: `child` is built in the parent's `build`, untouched by this widget's
`setState`, and Flutter skips rebuilding a child whose widget is identical to
the one already there. So the saving is the subtree's whole element rebuild, not
merely a closure call.

`builder`'s second parameter is nullable because `child` is optional. A builder
that reaches for a child it was not given should fail at the `!`, which names
the call site, rather than render something empty.

### `TomObserving`

```dart
TomObserving({Key? key, required Widget Function(BuildContext context) builder, List<TomObservable> observe = const []});
```

A Tom widget reads its texts when it is constructed, with the `params` it is
given, so it shows a changed observable only when it is constructed again.
`TomObserving` constructs its builder's widgets again whenever something they
show changes. It follows:

- **every observable in the `params`** of the Tom widgets its `builder`
  constructs: at the top level and inside plain maps and lists; a `TomClass`,
  `TomList` or `TomMap` as a whole, since it notifies for its members. A
  function value (`() => x`) is not followed;
- **every entry of `observe`**, for what the builder reads otherwise;
- **the resource revision**, `TomTextResourceProvider.appResourcesRevision`,
  which every change of the resource context (`TomResourceContext.setLocale`,
  `setTimeZone`, `setApplication`, `setHierarchy`) and every bundle reload
  bumps: a language or time-zone switch shows at once.

How it finds the `params`: the builder runs inside a collecting zone, and every
Tom widget constructor with `params` reports them to it
(`TomObservedParams.report`, `widget_base`). Only the widgets constructed during
the builder call are seen, not those their own `build` constructs later: wrap
those in a `TomObserving` of their own, or name the observable in `observe`.

The builder runs in the scope current when the `TomObserving` was constructed,
so its widgets resolve their ids as if constructed in its place. After every
build the followed set is compared with the previous one: an observable the
builder no longer shows is let go, a new one is followed; all are let go on
dispose. The registration logic is the one `TomObservingWidget` uses.

A notification that arrives while the tree is being built is applied after the
frame, unlike `TomObservingWidget`'s (see below): the resource revision may be
bumped by a widget that sets the locale or the time zone while it builds.

### `TomObsText`

A `TomText` that follows the observables in its `params` and the resource
revision: it takes exactly `TomText`'s parameters and builds a `TomText` with
them inside a `TomObserving`. The scope current when it is constructed is the
inner `TomText`'s, unless `scope` names one. It lives in `widgets/` beside
`TomText`.

#### Choosing `TomObsText` or `TomObserving`

| Shows | Use |
| ----- | --- |
| one text | `TomObsText` in place of the `TomText`: the same parameters, nothing to wrap |
| several Tom widgets of one model (a card, a row of a form, a summary) | one `TomObserving` around them |
| something a widget reads outside its `params` (`~flag ? … : …`, a `TomText(text: '${~name}')`) | `TomObserving` with the observable in `observe:` |
| one observable that picks the subtree, not its texts | `TomObservingWidget` |

Wrap as little as shows the value. A `TomObserving` constructs everything its
builder returns again on each change, so one around a whole page builds the
page again when a single counter moves; one around the card that shows the
counter builds the card.

#### What is not followed

| Not followed | Why | Instead |
| ------------ | --- | ------- |
| a function value, `params: {'count': () => items.length}` | it is called when the text reads it; what it reads is not known | name `items` in `observe:` |
| a value read in the builder rather than passed in `params` (`~name`, `name.get()`) | nothing reports it | name it in `observe:` |
| the widgets a child's `build` constructs later: a `TomListView.builder`'s items, your own widget whose `build` constructs `TomText`s | they are constructed after the builder returns, outside the collection | a `TomObserving` (or `TomObsText`) inside that `build`, or `observe:` |
| a `TomClass` member passed on its own, `params: {'name': customer.name}`, as part of the class | the member is followed, the class is not | pass the class, `params: {'customer': customer}`, when the text reads several members |

#### What a subscription costs

- **One registration per observable and widget.** Each followed observable
  holds one observer entry for each observing widget that follows it, added
  when it is first shown and removed when it is no longer shown or the widget
  is disposed. An observable no widget shows any more has no entry left.
- **One walk per build.** After the builder returns, the reported `params` are
  walked once (plain maps and lists recursively, an observable not looked
  into) and the followed set is compared with the previous one by identity.
  Both are proportional to what the builder's widgets were given.
- **One rebuild per change, of the observing widget's own subtree.** A change
  marks the `TomObserving` dirty; several changes before the next frame build
  it once. Its builder runs again and its widgets are constructed again, which
  reads their texts again — that is the work a change costs.
- **Every observing widget follows the resource revision.** A language or
  time-zone switch, or a reloaded bundle, rebuilds every `TomObserving` and
  `TomObsText` on screen in the same frame. That is what such a switch must do;
  it is also why the subtrees should be small.

The `core_flutter_ui_showcase` sample shows both widgets on its *Observing
widgets* screen: a counter and a list in `TomObsText`s, a `TomMap` shown by two
`TomText`s in one `TomObserving`, and a switch of the time zone of the reader
whose time beside it is shown in the new zone at once.

### `TomValueListenableObserver<T extends TomObservable>`

Adapts a `TomObservable` to `ValueListenable<T>`. `value` returns the observed
observable; `addListener` appends a callback fired on each
notification, and `removeListener` removes the one it is given. Use it to plug
kernel state into
`ValueListenableBuilder`, `AnimatedBuilder`, or anything else accepting a
`ValueListenable` — but read
[Lifecycle and Limitations](#lifecycle-and-limitations) first: **an adaptor held
beyond a single build must be disposed**.

## Lifecycle and Limitations

- **Automatic registration and migration.** `TomObservingWidgetState` follows the
  standard `State` lifecycle: it registers its observer in `initState`, migrates
  the registration to the new observable in `didUpdateWidget` when the parent
  rebuilds with a different `subState` (dropping the old one), and deregisters in
  `dispose`. A mutation after the widget unmounts therefore never triggers
  `setState() called after dispose()`.
- **The `key` chooses between migrating and starting over.** Which of those two
  paths runs is Flutter's ordinary element-reuse decision, and `key` is how a
  caller makes it:

  | The parent rebuilds with | Flutter | This widget |
  | ------------------------ | ------- | ----------- |
  | the same key (or none) | reuses the element | `didUpdateWidget` migrates the registration; the `State` is kept |
  | a different key | builds a new element | `initState` registers afresh; the old `State` is disposed and deregisters |

  The second is the normal wish when a list row rebinds to an unrelated model: a
  clean `State`, not a migrated one. It is also what lets the widget be used in a
  keyed or reorderable list at all, which is why `key` is worth naming here rather
  than leaving as boilerplate.
- **An adaptor is bound to one observable, for life.** `observable` is `final`:
  the constructor registers against that observable and nothing moves the
  registration. A settable field would produce an adaptor that reports one
  observable through `value` while `onNotify` fires from another — a
  `ValueListenableBuilder` rebuilding on one observable's changes while
  rendering the other's contents. Retargeting is what a new adaptor is for.
  `TomObservingWidget` migrates instead, and can, because a widget has a
  `didUpdateWidget` to migrate in; the adaptor has no lifecycle at all.

  The listener list is private for the same reason: reaching it would bypass
  `addListener` and `removeListener`, which is where registration is traced and
  where use after `dispose` is caught.
- **Construction subscribes; `dispose` is what ends it.** The adaptor registers
  itself on the observable in its constructor, and `TomValueListenableObserver.dispose()`
  is the only thing that deregisters it. An adaptor held beyond a single build —
  in a `State` field, which is the normal way to hold one — **must** be disposed,
  exactly like the `TomObservingWidget` it is the non-widget counterpart of:

  ```dart
  class _MyScreenState extends State<MyScreen> {
    late final TomValueListenableObserver<TomString> error =
        TomValueListenableObserver(widget.state.error);

    @override
    void dispose() {
      error.dispose();
      super.dispose();
    }
  }
  ```

  `removeListener` is **not** a substitute. It clears the Flutter listener and
  leaves the kernel registration in place, so the adaptor stays on the
  observer list and keeps running `onNotify`; refill the slot and it forwards
  again. After `dispose` there is no registration to resume from, and adding a
  listener to a disposed adaptor fails an `assert` rather than silently never
  firing. `dispose` is idempotent, and disposing one adaptor leaves any other
  adaptor on the same observable working.

  The weak-observer sweep below is not an answer here. It ends the subscription
  when the adaptor becomes unreachable *and* something else happens to notify —
  not a moment a caller can choose — and an adaptor still held in a field never
  becomes unreachable at all.
- **Which side holds which.** The two references point in opposite directions,
  and confusing them leads to reasoning about observer lifetime backwards:
  - The **observable holds its observers weakly**. `addObserver` stores a
    `WeakReference`, and `notifyObservers` prunes the ones whose target has been
    collected — so registering never kept the widget's `State` alive, and
    deregistering is not what releases it. See the kernel's
    [Memory Management](../../tom_core_kernel/doc/observable/observable.md#memory-management--you-must-retain-the-observer).
  - The **widget holds the observable strongly**, through the plain
    `final T subState` field. So for as long as the element is mounted, it is
    the *observable* that is kept alive by the widget — never the other way
    round. `dispose` removing the registration does nothing about that
    reference; unmounting the widget is what drops it.
- **What a caller may and may not do from inside a `build`.** Mutating an
  observable that something else observes, from inside a `build`, throws
  Flutter's "setState() or markNeedsBuild() called during build". That is
  deliberate and is not guarded against: the message names the widget that
  performed the mutation, which is where the mistake is. Deferring the rebuild
  to a post-frame callback would make it work — one frame late, every time,
  silently — trading a diagnosable failure for an undiagnosable one.

  The mutation itself carries no hint that it schedules anybody's rebuild: it is
  a plain `|` assignment. So the rule is about where state is written, not about
  which operator writes it — compute inside `build`, write outside it. A value
  that must be derived during layout belongs in a post-frame callback the
  *application* schedules, where the one-frame delay is a decision somebody made
  rather than one the framework made for them.

  Reading an observable during a build is unaffected, and is what the builder is
  for.
- **A notification arriving after teardown is a no-op.** `onNotify` returns early
  when the `State` is no longer `mounted`. `dispose` deregisters, so the ordinary
  path never reaches that check; the window it closes is the kernel's.
  `TomObservable.notifyObservers` iterates a **snapshot** taken before the loop,
  so an observer removed by an earlier observer's `onNotify` in the same round is
  still notified — and without the guard that is a `setState` on a disposed
  `State`.
- **Deregistration buys promptness, not leak prevention.** Because the
  registration was weak all along, the `removeObserver` in `dispose` is not
  standing between the application and a leak. What it buys is a *known moment*:
  notifications stop when the widget leaves the tree rather than whenever the
  collector next runs, which is what keeps a post-unmount mutation from reaching
  a disposed `State`. The corollary is the part worth remembering — an observer
  that is still reachable but no longer wanted **keeps receiving notifications
  for as long as something else holds it**. Collection is not a substitute for
  removing it.
- **`TomValueListenableObserver` is a real multicast `Listenable`.** `addListener`
  appends and `removeListener` removes the callback it is given, so one adaptor
  may be handed to any number of consumers — two `ValueListenableBuilder`s, a
  builder plus an `AnimatedBuilder`, a manual registration in a
  `State.initState` — and each is notified.

  That it keeps the contract matters more than it sounds. A `Listenable` is
  *structurally* substitutable wherever Flutter asks for one: nothing at a call
  site distinguishes an adaptor that multicasts from one that does not, so an
  implementation that replaced on add would leave the first consumer silently
  not rebuilding, with no error anywhere to find.

  Flutter's own corner semantics apply, and each is asserted by the suite:
  - registering the same callback **twice** makes it fire twice, and one
    `removeListener` undoes one registration — the list counts registrations
    rather than de-duplicating them;
  - removing a callback that was **never registered** does nothing, rather than
    silencing the adaptor;
  - a listener may **add or remove listeners while being notified.** Dispatch
    walks a snapshot, so one removed mid-notification does not shift those after
    it, and one added mid-notification is called on the next notification rather
    than this one.

  `removeListener` is tolerated after `dispose`, unlike `addListener`: a widget
  tearing down cannot always control whether the listenable it registered on was
  disposed first, and refusing the call would turn a correct teardown into a
  crash.

---

## Dependencies

| Dependency | Kind | Imported by | For |
| ---------- | ---- | ----------- | --- |
| `dart:collection` | dart | `tom_observation_set.dart` | `LinkedHashSet.identity`, `UnmodifiableSetView`: the followed set, by identity |
| `flutter` | package | `tom_observing.dart`, `tom_observing_widget.dart`, `tom_value_listenable_observer.dart` | `StatefulWidget`/`State`, `ValueListenable`, and the frame phase a notification arrives in |
| `tom_core_kernel` | package | `tom_observation_set.dart`, `tom_observing.dart`, `tom_observing_widget.dart`, `tom_value_listenable_observer.dart` | `TomObservable` and `TomObserver`, the observation primitives these adapters bridge; `TomScope`; `TomTextResourceProvider.appResourcesRevision` |
| [widget_base](widget_base.md) | module | `tom_observing.dart` | `TomObservedParams`, the collector the Tom widgets report their `params` to |
