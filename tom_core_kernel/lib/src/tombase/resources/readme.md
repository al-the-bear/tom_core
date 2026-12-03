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
| `TomTexts` | The texts of a component that is no widget (a service, a controller, a pure-Dart package): constructed inside a scope, it reads an id as `<scope path>.<id>` from the provider, with `${name}` parameters filled. |
| `TomTextTemplate` | The text language: parses a text once and renders it with parameters, context values, imports, functions, conditions and repetitions. `TomTextTemplateException` reports a text that cannot be rendered. A raw text (`@raw:…`) is delivered unrendered. `renderRestricted` renders any string under a `TomTextPolicy` (`userText`, `standalone`) without the resource system; `sanitize` escapes what a policy does not allow in a user's text (`TomTextSanitized`, `TomTextFinding`). |
| `TomTextFunctions` / `TomTextFunction` / `TomTextFunctionContext` | The registry of the functions a text may call (`upper`, `default`, `plural`, and `number`, `currency`, `date`, `zone` on `package:intl` and the time-zone database, …), which an application extends; the shape of such a function; and what it knows of its caller. |
| `TomTextLookup` / `TomTextHierarchyLookup` | Where the engine finds the texts an import names: a function from a key (and, for `@{key@stem}`, a named hierarchy) to the stored text. |
| `TomResourceSource` / `TomMemoryResourceSource` / `TomChainedResourceSource` | Where resource trees and files come from, asynchronously: the tree of a stem in a locale, the content of a file. Memory for tests and trees built in code, a directory in `TomFileResourceSource` (exported from `tom_core_kernel_io.dart`), Flutter assets in `tom_core_flutter`; a chain asks several in order (a database before files). `TomResourceDocument` and `TomResourceFile` are what they answer. |
| `TomResourceHierarchy` / `TomResourceTree` | The structural resolver: an ordered list of stems, each with its locale chain (`app`, `app_de`, `app_de_CH`) and its context stems (`app@EU`, `app@EU@Hamburg`), merged into one tree per locale and context path whose `@ref:`, `@file:`, `@tree:`, `...` and `@remove` values and key directives (`<name>@<path>@<stem>`) are resolved; a deferred `@ref:` (markers in its path) stays and is read at each lookup (`TomDeferredReference` for object reads). `TomResourceStructureException` names what cannot be resolved. Without a locale chain (`localized: false`) it reads configuration and authorization files. The two providers are built over one (`fromHierarchy`): lookups read the tree of the current context, and a change of the application's context loads the new tree. |
| `TomPluralRules` | The plural form (`one`, `few`, `other`, …) a count takes in a language. |
| `TomResourceContext` | The values every lookup can read: language and country, an application's values, a server request's values (zone-carried). |
| `TomTextScriptEvaluator` / `TomTextScriptScope` | The hook for `!{ … }` scripts: an application installs an evaluator; Tom Core has none. |

Whether one is installed is asked with
`TomTextResourceProvider.isAppResourceProviderInstalled` (and
`TomConfigResourceProvider.isAppConfigProviderInstalled`), which neither throw
nor log.

The app-wide provider is installed once via
`TomTextResourceProvider.setAppResourceProvider(...)`.

## The text language, and texts outside widgets

A text is written in a small language (`TomTextTemplate`): `${name}` is a
parameter, `#{name}` a value of the resource context (`TomResourceContext`),
`@{key}` another text, `${x|upper}` a function of the registry
(`TomTextFunctions`), `%{if …}…%{endif}` and `%{for …}…%{endfor}` a
conditional or repeated part. Braces without a prefix are plain text. A
parameter without a value stays as written; a text that is not well formed
throws a `TomTextTemplateException` naming its key. The reference of the
language, the structural values (`@ref:`, `@file:`, `@tree:`, `...`,
`@remove`, key directives, deferred references), the locale chain and the context stems included, is
[`doc/resources/text_language.md`](../../../../doc/resources/text_language.md).

A widget reads its texts under its scope path and its `tomId`; code that is no
widget holds a `TomTexts`, which captures the scope current when it is
constructed:

```dart complete
import 'package:tom_core_kernel/tom_core_kernel.dart';

void main() {
  TomTextResourceProvider.setAppResourceProvider(
    TomTextResourceProvider.from({
      'files': {
        'rename': {'doneMessage': r'Renamed ${from} to ${to}.'},
        'resultsMessage': {'one': '1 result', 'other': r'${count} results'},
      },
    }),
  );
  // An application constructs the component inside the scope it mounts it
  // under; the component's TomTexts remembers that scope.
  final texts = TomScope.withScope('files', () => TomTexts());
  print(texts.text('rename.doneMessage', params: {'from': 'a', 'to': 'b'}));
  // Renamed a to b.
  print(texts.count('resultsMessage', 3)); // 3 results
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
