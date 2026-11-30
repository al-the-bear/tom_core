# resources

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and internal (`publish_to: none`).

Text- and config-resource lookup. A `TomTextResourceProvider` resolves keys
(flat `'title'` or dotted `'screens.home.title'`) against a nested resource map,
falling back to the key itself so missing strings are visible during
development. The provider feeds the labels/hints used by the forms and UI layers.
A bundle that holds one dotted key both as a nested path and as a literal flat
key is logged once per key (`tomLog.warn`), because the two accessor families
can answer such a key differently.

## Key types

| Type | Responsibility |
| ---- | -------------- |
| `TomTextResourceProvider` | Resolves text resources; `from(map)` / `load(loader)` construct it, `getText` / `getTextOrNull` look up. |
| `TomConfigResourceProvider` | Same resolution model applied to configuration values. |
| `TomResourceException` | Raised when a provider is read before one is installed (`resources.text_provider.not_installed`) — a bootstrap bug reported at the first read rather than by rendering the whole UI in raw keys. |
| `TomTexts` | The texts of a component that is no widget (a service, a controller, a pure-Dart package): constructed inside a scope, it reads an id as `<scope path>.<id>` from the provider, with `{name}` parameters filled. |

Whether one is installed is asked with
`TomTextResourceProvider.isAppResourceProviderInstalled` (and
`TomConfigResourceProvider.isAppConfigProviderInstalled`), which neither throw
nor log.

The app-wide provider is installed once via
`TomTextResourceProvider.setAppResourceProvider(...)`.

## Texts with parameters, and texts outside widgets

A text may hold `{name}` placeholders (`Renamed {from} to {to}.`).
`fillTextParams(text, params)` fills them in one pass: a placeholder without a
value stays as written, and an inserted value is never filled again. A widget
reads its texts under its scope path and its `tomId`; code that is no widget
holds a `TomTexts`, which captures the scope current when it is constructed:

```dart complete
import 'package:tom_core_kernel/tom_core_kernel.dart';

void main() {
  TomTextResourceProvider.setAppResourceProvider(
    TomTextResourceProvider.from({
      'files': {
        'rename': {'doneMessage': 'Renamed {from} to {to}.'},
      },
    }),
  );
  // An application constructs the component inside the scope it mounts it
  // under; the component's TomTexts remembers that scope.
  final texts = TomScope.withScope('files', () => TomTexts());
  print(texts.text('rename.doneMessage', params: {'from': 'a', 'to': 'b'}));
  // Renamed a to b.
}
```

## Announcing bundle changes

Installing a provider — or assigning a new map to the installed provider's
`resources` — bumps the observable `TomTextResourceProvider.appResourcesRevision`
(a `TomInt`). Mutating the installed map *in place* cannot be detected, so call
`TomTextResourceProvider.notifyAppResourcesChanged()` after doing so. That rule
is a stated contract rather than an enforced one, deliberately: the only
read-only view that would enforce it for nested values is a deep copy, which
drops the element type of every stored collection.

This is what makes a locale switch visible to derived observables: an
[`observable`](../observable/readme.md) `TomObservableEnum` observes the
revision and re-notifies, so bound widgets re-render their labels without the
caller rebuilding them.

## Quick start

```dart complete
import 'package:tom_core_kernel/tom_core_kernel.dart';

void main() {
  final provider = TomTextResourceProvider.from({
    'screens': {
      'home': {'title': 'Welcome'},
    },
  });

  print(provider.getText('screens.home.title')); // Welcome
  print(provider.getText('missing.key'));        // missing.key  (fallback)
}
```

---

Part of [`tom_core_kernel`](../../../../README.md) — see the package README for
installation, the full module map, and ecosystem context.
