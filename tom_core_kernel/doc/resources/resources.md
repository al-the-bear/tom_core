# Resources Module

The Resources module provides singleton-based resource management for applications, enabling centralized access to text resources (localized strings, UI labels) and configuration values (settings, feature flags).

## Table of Contents

- [Overview](#overview)
- [Bootstrap](#bootstrap)
- [Quick Start](#quick-start)
  - [1. Set Up Text Resources](#1-set-up-text-resources)
  - [2. Access Text Resources](#2-access-text-resources)
  - [3. Set Up Configuration](#3-set-up-configuration)
  - [4. Access Configuration](#4-access-configuration)
    - [Reading a typed configuration value](#reading-a-typed-configuration-value)
  - [5. Easy client integration](#5-easy-client-integration)
- [Core Components](#core-components)
  - [TomTextResourceProvider](#tomtextresourceprovider)
  - [TomConfigResourceProvider](#tomconfigresourceprovider)
  - [Fallback: key vs. null](#fallback-key-vs-null)
  - [Observing bundle changes](#observing-bundle-changes)
  - [Texts with parameters, and texts outside widgets](#texts-with-parameters-and-texts-outside-widgets)
  - [Stems, hierarchies and sources](#stems-hierarchies-and-sources)
- [Usage Examples](#usage-examples)
  - [Loading Resources from JSON Assets](#loading-resources-from-json-assets)
  - [Environment-Specific Configuration](#environment-specific-configuration)
  - [Localization Support](#localization-support)
  - [Feature Flags](#feature-flags)
- [Best Practices](#best-practices)
  - [1. Initialize Early](#1-initialize-early)
  - [2. Use Hierarchical Keys](#2-use-hierarchical-keys)
  - [3. Handle Missing Resources Gracefully](#3-handle-missing-resources-gracefully)
  - [4. Type Safety for Configuration](#4-type-safety-for-configuration)
  - [5. Avoid Reloading in Production](#5-avoid-reloading-in-production)
- [Architecture Notes](#architecture-notes)
  - [Singleton Pattern](#singleton-pattern)
  - [Hierarchical Access](#hierarchical-access)
    - [What a segment can descend into](#what-a-segment-can-descend-into)
    - [A literal dotted key, and the same key in both shapes](#a-literal-dotted-key-and-the-same-key-in-both-shapes)
  - [What the silence covers](#what-the-silence-covers)
- [Dependencies](#dependencies)

---

## Overview

| Type | Kind | Purpose |
| ---- | ---- | ------- |
| `TomTextResourceProvider` | class | Provides localized text over a JSON tree with key fallback; `appResourcesRevision` announces bundle changes. |
| `TomConfigResourceProvider` | class | Provides config values over a JSON tree. |
| `TomResourceException` | class | Thrown when the resource providers are used outside their contract. |
| `TomTexts` | class | The texts of a component that is no widget, read by id under the scope it was constructed in, with `${name}` parameters filled. |
| `TomTextTemplate` | class | A text of the resource language, parsed once: parameters, context values, imports, functions, conditions and repetitions. |
| `TomTextTemplateException` | class | Raised for a text that cannot be parsed or rendered; names the text's key, the place and the kind of fault. |
| `TomTextPolicy` | class | What a text may use when it is rendered under a policy or cleaned: `userText` (text a user typed), `standalone` (any string without the resource system). |
| `TomTextFinding` | class | A marker a policy does not allow, or a text that does not parse: kind, detail, position. |
| `TomTextSanitized` | class | What `TomTextTemplate.sanitize` answers: the cleaned text and its findings. |
| `TomTextFunctions` | class | The registry of the functions a text may call; an application registers its own. |
| `TomTextFunctionContext` | class | What a text function knows about the text that calls it. |
| `TomPluralRules` | class | The plural form a count takes in a language, by the CLDR rules. |
| `TomResourceContext` | class | The values every lookup can read: language, country, an application's and a request's own. |
| `TomTextScriptEvaluator` | class | Evaluates the scripts of `!{ … }` markers; installed by an application. |
| `TomTextScriptScope` | class | What a script of a `!{ … }` marker may read. |
| `TomTextLookup` | typedef | Answers the text stored under a key, or null: where the engine finds imported texts. |
| `TomTextFunction` | typedef | A function a text calls by name. |
| `TomTextHierarchyLookup` | typedef | Answers the text under a key of a named hierarchy (`@{key@stem}`), or null. |
| `TomResourceSource` | class | Where resource trees and files come from, asynchronously: `loadTree(stem, locale)` and `loadFile(path)`; `chain` asks several in order. |
| `TomMemoryResourceSource` | class | Resource files held in memory, by path: trees or texts. |
| `TomChainedResourceSource` | class | Several sources asked in order; the first that has a tree or file answers it. |
| `TomFileResourceSource` | class | Resource files under a directory (`dart:io`); exported from `tom_core_kernel_io.dart`, not from the platform-neutral barrel. |
| `TomResourceDocument` | class | A tree a source loaded, with its file and source. |
| `TomResourceFile` | class | A file a source loaded: its text, path and source. |
| `TomResourceHierarchy` | class | An ordered list of stems, each with its locale chain and context stems, merged into one resolved tree per locale and context path. |
| `TomResourceTree` | class | A tree resolved for one locale and context path, with the named hierarchies it uses. |
| `TomResourceStructureException` | class | A structural directive that cannot be resolved: a missing target or file, a cycle, a malformed directive; names the chain, source, file and key. |
| `TomDeferredReference` | class | Reads a deferred reference (`@ref:` with `${…}` / `#{…}` in its path, left in a built tree) for an object read: a subtree, a configuration value, a grade; its first existing alternative, null when none exists. |

The module consists of two main providers:

| Provider | Holds | Accessors | Observable |
|----------|-------|-----------|------------|
| `TomTextResourceProvider` | Everything the user sees: localized strings, UI labels, messages — and the non-String values that travel with them, such as TextStyles and Colors | String family (`getText`, `getTextOrNull`, `exists`) **and** object family (`getObject`, `getObjectOrNull`, `existsObject`) | Yes — `appResourcesRevision` |
| `TomConfigResourceProvider` | How the application is set up: API endpoints, feature flags, timeouts | Object family only (`getObject`, `getObjectOrNull` and `exists`) | No — by design; see below |

**Both bundles are `Map<String, dynamic>` and both hold values of any type.**
The split is by *purpose*, not by value type: a Color belonging to the theme is
a text resource, and a `bool` feature flag is configuration. Two consequences
follow, and they are the reason the split is worth having:

- Only the text provider is observable. `appResourcesRevision` exists because a
  locale or theme switch has to re-render. Configuration is installed at
  bootstrap and captured by its consumers when they are built — a declared
  client setting takes its baseline at declaration, a `TomProperty` at
  construction — so a counter would notify nothing that could act on it.
  **Installing a configuration provider is therefore silent**: it bumps no
  revision of its own and deliberately does not borrow the text provider's.
  Replacing it later is allowed and every read after the install answers from
  the new provider, but a value captured before it keeps its old value; an
  application that swaps configuration at a session boundary — a per-user
  bundle after sign-in — rebuilds what depends on it itself. A counter is worth
  adding only once configuration has to change under a running screen.
- Only the text provider has the String-specific accessors. `getText` on a
  non-String value reports the key as missing (that is what "text accessor"
  means), so a TextStyle stored in the text bundle is read with `getObject` /
  `getObjectOrNull`, not `getText`.

So do not reach for `TomConfigResourceProvider` merely because a value is not a
`String` — it has no revision counter, and its accessors are a strict subset.

Both providers share similar patterns:
- **Singleton access** for application-wide resource sharing
- **Explicit bootstrap** — the singleton is installed once at startup; there is
  no lazy first-access creation (see [Bootstrap](#bootstrap))
- **Hierarchical key access** using dot notation (e.g., `'app.settings.theme'`),
  which walks String-keyed maps only — see
  [What a segment can descend into](#what-a-segment-can-descend-into)
- **Deferred loading** with optional loader functions
- **Fallback behavior** returning the key when a resource is not found

## Bootstrap

Both providers must be installed before anything reads them:

```dart
TomTextResourceProvider.setAppResourceProvider(TomTextResourceProvider.from({}));
TomConfigResourceProvider.setAppConfigProvider(TomConfigResourceProvider.from({}));
```

`getAppResources()` and `getAppConfig()` throw
`resources.text_provider.not_installed` /
`resources.config_provider.not_installed` until that has happened. An
application with no bundle installs an empty one — every lookup then echoes its
key, which is the intended degradation. Not installing at all is a bootstrap
bug, and it is reported at the first read rather than rendering the whole UI in
raw keys.

Reading before the install is the bug; *asking* whether a bundle is installed
is not, and it neither throws nor logs:

```dart
if (!TomTextResourceProvider.isAppResourceProviderInstalled) {
  // A component that can run in an application without a bundle.
  TomTextResourceProvider.setAppResourceProvider(TomTextResourceProvider.from({}));
}
```

`TomConfigResourceProvider.isAppConfigProviderInstalled` asks the same of the
configuration. Catching the exception of `getAppResources()` instead would
write an `ERROR` line and a stack trace to the log on every check, because the
exception logs itself.

Installation is the *only* way a bundle becomes application-wide, and that is
what keeps `appResourcesRevision` honest: every installed bundle went through
the one call that bumps the counter. A lazily self-installing lookup could not
make that promise — it would put a bundle in place at revision 0, so observers
registered before the first lookup would never hear about the bundle the lookup
itself had just loaded.

Test suites install in `setUp` (or, for Flutter packages, once in
`test/flutter_test_config.dart`), exactly as an application installs in
`main()`.

`clearAppResourceProvider()` / `clearAppConfigProvider()` return the process to
the un-bootstrapped state. They are annotated `@visibleForTesting`: without
them the first install is unobservable, because nothing else can get back to
"nothing installed". Clearing deliberately does *not* bump the revision —
observers woken by it would read a bundle that is no longer there.

## Quick Start

### 1. Set Up Text Resources

```dart
import 'package:tom_core_kernel/tom_core_kernel.dart';

// Option A: Build the bundle in a function. The loader runs here, during the
// install — not at first access — so it has to produce the map without
// awaiting. For a source that only yields a `Future` (a JSON asset, a file, a
// download), see "Loading Resources from JSON Assets" below.
TomTextResourceProvider.setAppResourceProvider(
  TomTextResourceProvider.load(() => {
    'app': {
      'title': 'My Application',
      'version': '1.0.0',
    },
    'messages': {
      'welcome': 'Welcome to the app!',
      'goodbye': 'See you later!',
    },
  }),
);

// Option B: Create from an existing map
final provider = TomTextResourceProvider.from({
  'greeting': 'Hello, World!',
});
TomTextResourceProvider.setAppResourceProvider(provider);
```

### 2. Access Text Resources

```dart
// Get the singleton instance
final resources = TomTextResourceProvider.getAppResources();

// Retrieve text values
String title = resources.getText('app.title');           // 'My Application'
String welcome = resources.getText('messages.welcome');  // 'Welcome to the app!'

// Check if a resource exists
if (resources.exists('messages.optional')) {
  showMessage(resources.getText('messages.optional'));
}

// Missing resources return the key itself
String missing = resources.getText('unknown.key');       // 'unknown.key'
```

### 3. Set Up Configuration

```dart
// Install the configuration bundle at startup.
TomConfigResourceProvider.setAppConfigProvider(
  TomConfigResourceProvider.load(() => {
    'api': {
      'baseUrl': 'https://api.example.com',
      'timeout': 30000,
    },
    'features': {
      'darkMode': true,
      'analytics': false,
      'maxItems': 100,
    },
  }),
);
```

### 4. Access Configuration

```dart
final config = TomConfigResourceProvider.getAppConfig();

// Retrieve typed configuration values. Cast the nullable accessor and supply a
// default — see "Reading a typed configuration value" below for why.
final apiUrl = config.getObjectOrNull('api.baseUrl') as String? ?? '';       // 'https://api.example.com'
final timeout = config.getObjectOrNull('api.timeout') as int? ?? 5000;       // 30000
final darkMode = config.getObjectOrNull('features.darkMode') as bool? ?? false; // true

// Check if configuration exists
if (config.exists('features.experimental')) {
  enableExperimentalFeatures();
}
```

#### Reading a typed configuration value

`getObject` returns `Object` and, on a miss, echoes the key back **as a
`String`**. That lenient fallback is right for text — a label renders as its key
instead of crashing — but configuration is cast, so the miss lands on the cast:

```dart
config.getObject('api.timeout') as int;   // 30000 when present
config.getObject('api.retries') as int;   // throws: String is not a subtype of int
config.getObject('api.retries') as int?;  // throws too — the miss value is a
                                          // non-null String, not null
```

The `TypeError` names `String` and `int` and never names the key, so it does not
say which setting is missing. Two forms avoid it:

```dart
// Preferred: one lookup, cannot throw on absence.
final timeout = config.getObjectOrNull('api.timeout') as int? ?? 5000;

// Equivalent, two lookups — use when the branch does more than pick a default.
final retries = config.exists('api.retries')
    ? config.getObject('api.retries') as int
    : 3;
```

Cast `getObject` directly only where a miss is genuinely impossible.

### 5. Easy client integration

Use a simple extension like this to make text resources and configuration available anywhere

```dart
import 'package:tom_core_kernel/tom_core_kernel.dart';

extension TomResourceExtension on Object {
  String Function(String) get t =>
      TomTextResourceProvider.getAppResources().getText;
  bool Function(String) get translationExists =>
      TomTextResourceProvider.getAppResources().exists;
  Object Function(String) get c =>
      TomConfigResourceProvider.getAppConfig().getObject;
  bool Function(String) get configExists =>
      TomConfigResourceProvider.getAppConfig().exists;

  /// Reads a configuration value of type [T], falling back to [orElse] when the
  /// key is absent. Goes through `getObjectOrNull` so a miss is `null` and takes
  /// the default, rather than the echoed key blowing up the cast.
  T config<T>(String key, T orElse) =>
      TomConfigResourceProvider.getAppConfig().getObjectOrNull(key) as T? ??
      orElse;
}
```

```dart
final timeout = config('api.timeout', 5000);        // int
final darkMode = config('features.darkMode', false); // bool
```

This extension is a real file, not a sketch: it lives in the UAM sample
application at `tom_uam/tom_uam_client/lib/uam/utils/tom_resource_extension.dart`.

## Core Components

### TomTextResourceProvider

A singleton provider for application-facing resources: text (localized strings,
labels, messages) plus the arbitrary object values that belong with it —
TextStyles, Colors, and other look-and-feel settings. The String family and the
object family below address the same bundle; which one you use depends on the
type of the value at the key, not on which provider holds it.

#### Static Members

| Member | Type | Description |
|--------|------|-------------|
| `loader` | `Map<String, dynamic> Function()?` | Optional function the default constructor builds the bundle from — every construction, not just the singleton's. Declares *how* to build, not *when* to install. **Process-wide and persistent**: it stays set, so later providers built for local scopes pick it up too. **Synchronous** — asynchronous sources are awaited before the install instead |
| `appResourcesRevision` | `TomInt` | Observable revision counter, bumped whenever the installed bundle changes |
| `notifyAppResourcesChanged()` | Method | Bumps `appResourcesRevision` after an in-place edit of the installed bundle — a manual contract by design; see [Observing bundle changes](#observing-bundle-changes) |
| `setAppResourceProvider()` | Method | Sets the application-wide provider instance and bumps `appResourcesRevision` |
| `getAppResources()` | Method | Returns the installed provider; throws `resources.text_provider.not_installed` if there is none |

#### Constructors

| Constructor | Description |
|-------------|-------------|
| `TomTextResourceProvider()` | Creates provider using static `loader` if set |
| `TomTextResourceProvider.load(loader)` | Creates provider with a custom loader function |
| `TomTextResourceProvider.from(map)` | Creates provider from an existing map |

#### Instance Members

| Member | Type | Description |
|--------|------|-------------|
| `resources` | `Map<String, dynamic>` | The resource bundle. Assigning a new map to the **installed** provider bumps `appResourcesRevision` |
| `exists(key)` | `bool` | Checks if a **String** value exists at the path |
| `existsObject(key)` | `bool` | Checks if **any** value (of any type) exists at the path |
| `getText(key)` | `String` | Returns the text value, or the **key itself** if not found |
| `getTextOrNull(key)` | `String?` | Returns the text value (Strings only), or **`null`** if not found |
| `getObject(key)` | `Object` | Returns the value (any type), or the **key itself** if not found |
| `getObjectOrNull(key)` | `Object?` | Returns the value (any type), or **`null`** if not found |

### TomConfigResourceProvider

A singleton provider for how the application is set up — endpoints, feature
flags, timeouts. It holds values of any type, as the text provider does; what
distinguishes it is that its contents are read at the point of use rather than
rendered, so it carries no revision counter and no String-specific accessors.
Installing it announces nothing — see the provider comparison in the
[Overview](#overview) for why that is a decision rather than a gap.

#### Static Members

| Member | Type | Description |
|--------|------|-------------|
| `loader` | `Map<String, dynamic> Function()?` | Optional function the default constructor builds the bundle from — every construction, not just the singleton's. Declares *how* to build, not *when* to install. **Process-wide and persistent**: it stays set, so later providers built for local scopes pick it up too. **Synchronous** — asynchronous sources are awaited before the install instead |
| `setAppConfigProvider()` | Method | Sets the application-wide provider instance. Announces nothing: there is no configuration revision, and the text provider's `appResourcesRevision` is not bumped. Reads after the call see the new provider; values captured earlier do not |
| `getAppConfig()` | Method | Returns the installed provider; throws `resources.config_provider.not_installed` if there is none |

#### Constructors

| Constructor | Description |
|-------------|-------------|
| `TomConfigResourceProvider()` | Creates provider using static `loader` if set |
| `TomConfigResourceProvider.load(loader)` | Creates provider with a custom loader function |
| `TomConfigResourceProvider.from(map)` | Creates provider from an existing map |

#### Instance Methods

| Method | Return Type | Description |
|--------|-------------|-------------|
| `exists(key)` | `bool` | Checks if any value exists at the path |
| `getObject(key)` | `Object` | Returns the value (any type), or the **key itself** if not found |
| `getObjectOrNull(key)` | `Object?` | Returns the value (any type), or **`null`** if not found |

> **Note:** both accessors return `Object`, so callers cast. Cast
> `getObjectOrNull` with a default — `config.getObjectOrNull('api.timeout') as
> int? ?? 5000` — not `getObject`, whose echoed key is a `String` that makes the
> cast throw. See [Reading a typed configuration value](#reading-a-typed-configuration-value).
> The three accessors here are the whole surface. `getTextOrNull` — the only
> genuinely String-specific accessor in the module — lives on
> [`TomTextResourceProvider`](#tomtextresourceprovider), as does `existsObject`,
> whose role is filled here by `exists`. `getObject` is named identically on
> both providers, and does the same thing on both.

### Fallback: key vs. null

The `getText` / `getObject` accessors return the **lookup key itself** when a
resource is missing. This is convenient during development — an unresolved key
renders visibly instead of crashing — but it means "missing" and "the value
happens to equal the key" are indistinguishable. When you need to branch on
presence (rather than render a placeholder), prefer the `OrNull` variants:

```dart
final resources = TomTextResourceProvider.getAppResources();

// Placeholder behaviour — shows the key when missing.
String label = resources.getText('screens.home.title');

// Presence behaviour — null when missing.
String? optional = resources.getTextOrNull('screens.home.subtitle');
if (optional != null) showSubtitle(optional);

// getObjectOrNull avoids the exists()+get double lookup. Both providers have it.
final retries = resources.getObjectOrNull('api.retries') as int? ?? 3;

final config = TomConfigResourceProvider.getAppConfig();
final timeout = config.getObjectOrNull('api.timeout') as int? ?? 5000;
```

On the config provider this is not merely tidier — it is the difference between
a default and a crash, because `getObject`'s echoed key is a `String` and the
cast that follows it is not.

#### A key that is present and holds null

"Missing" covers one more case than the name suggests: a key that **is** in the
bundle but holds `null` is reported exactly like a key that was never there.
Every accessor on both providers behaves this way, for a flat key and a dotted
path alike:

```dart
final resources = TomTextResourceProvider.from({
  'flat': null,
  'nested': {'leaf': null},
});

resources.exists('flat');              // false
resources.existsObject('nested.leaf'); // false
resources.getTextOrNull('flat');       // null
resources.getObjectOrNull('flat');     // null
resources.getObject('nested.leaf');    // 'nested.leaf' — the key echoed back
```

This is worth knowing because bundles are usually JSON, `null` is a legal JSON
value, and translation tooling routinely emits it for a string that has not been
translated yet. Such a key takes the missing branch and renders its key — which
is the intended fallback, just reached by a route you did not plan for.

The accessors have nowhere to report a third state: `exists` returns `bool` and
`getObjectOrNull` returns `Object?`, so "present, but null" has no slot. The
information is not lost, though — `resources` is public, and the underlying
`lookupObjectInTree` distinguishes the two cases (a present null is
`found: true` with a `null` value, an absent key `found: false`). A caller that needs the distinction reads it
directly:

```dart
final untranslated = resources.resources.containsKey('flat') &&
    resources.getTextOrNull('flat') == null;
```

### Observing bundle changes

Text derived from the resource bundle — a translated label held in a widget, a
localized enum caption — has to be re-derived when the bundle is swapped, for
example on a language change. `TomTextResourceProvider.appResourcesRevision` is
a `TomInt` that exists for exactly that: observe it, and re-read your resources
when it fires.

```dart
// Retain the returned observer — observers are held weakly.
final observer = TomTextResourceProvider.appResourcesRevision >> (_) {
  rebuildLocalizedCaptions();
};

// Installing a new bundle bumps the revision, so the observer fires.
TomTextResourceProvider.setAppResourceProvider(
  TomTextResourceProvider.from(germanResources),
);

// Assigning a new map to the *installed* provider bumps it too.
TomTextResourceProvider.getAppResources().resources = frenchResources;
```

In-place mutation of the map cannot be detected — the setter never runs — so
announce it yourself:

```dart
TomTextResourceProvider.getAppResources().resources['app.title'] = 'Renamed';
TomTextResourceProvider.notifyAppResourcesChanged();
```

That is a manual contract, and it is kept manual on purpose. Every ordinary
change — installing a provider, assigning a new map, and so every locale switch
— already announces itself; an in-place edit is the rare case, and it has an
explicit signal. Enforcing it would take a read-only view of the bundle, and
none both protects it and leaves it as stored: an unmodifiable top-level view
leaves nested maps and lists writable, so the likeliest edits would still be
silent, while a deep read-only copy rebuilds every nested collection and loses
its element type — a `List<Color>` palette would read back as `List<dynamic>`
and fail its owner's cast. So `resources` hands out the live map, typed
collections intact, and a missed call shows as stale text rather than as an
error.

Assigning `resources` on a provider that is *not* the installed one is silent by
design: a provider nobody reads from has not changed anything
application-visible.

`appResourcesRevision` is what `TomObservableEnum` observes to keep its display
strings current, so a language switch re-renders bound widgets without the
caller rebuilding them — see [`observable`](../observable/observable.md).

### Texts with parameters, and texts outside widgets

A text is written in the **text language** of the resources:
`${name}` is a parameter, `#{name}` a value of the resource context,
`@{key}` another text, `${x|upper}` a function applied to a value, and
`%{if …}…%{endif}` / `%{for …}…%{endfor}` a part that is conditional or
repeated. Braces without a prefix are plain text. The reference, with every
function and every error, is [text_language.md](text_language.md).

```dart
fillTextParams(r'Row has ${count} errors in ${field}.', {'count': 3, 'field': 'Name'});
// Row has 3 errors in Name.
```

- A parameter without a value (not passed, or null) stays as written, so it
  shows on screen while developing.
- An inserted value is never rendered again: a value that itself holds a
  marker is shown as it is.
- A value is shown by its `toString()`. A package family with a text
  reference type of its own passes `valueToText`, which resolves such a value
  before it is inserted.
- In Dart source a text is a raw string (`r'…'`), because `${` in an ordinary
  string is Dart's own interpolation.

`getText` answers a text **as written**; rendering is done by the readers:
`fillTextParams` for a text that is at hand, `TomTexts` (below) and
`TomTextTemplate.renderText` for a text with its key, which a relative import
(`@{.sibling}`) starts from.

A widget reads its texts under its scope path and its `tomId`. Code that is no
widget (a service, a controller, a module, a pure-Dart package) holds a
`TomTexts`. It captures `TomScope.current` when it is constructed, and reads an
id as `<scope path>.<id>` (`TomScope.joinPath`, the rule every resource path
follows):

```dart
class RenameService {
  final TomTexts _texts = TomTexts();

  String done(String from, String to) =>
      _texts.text('rename.doneMessage', params: {'from': from, 'to': to});
}

// The application mounts the package under `files`:
final service = TomScope.withScope('files', () => RenameService());
service.done('a', 'b'); // reads files.rename.doneMessage
```

- The scope is fixed at construction, so a callback that runs outside it
  still reads the component's own texts; the provider is read at every lookup,
  so a text follows a language switch.
- `text` answers the full path for a missing text, `textOrNull` answers
  `null`, `exists` asks, `run(body)` runs a body in the scope.
- `count(id, n)` reads a count text: the entry of `id` named after the plural
  form of `n` in the current language (`one`, `other`, …; `zero` for 0 when
  there is one), rendered with `count`.
- Without an installed provider, a lookup throws `TomResourceException`, like
  every other read of the application's provider. A `TomTexts` may be given a
  provider of its own instead (`TomTexts(scope, provider)`).

The **resource context** (`TomResourceContext`) holds the values every lookup
can read: the language and the country (`setLocale`), the reader's time zone
(`setTimeZone`, which every date and time is shown in), an application's own
values (`setApplication`), and a server request's (`run`, carried by the zone).
The **function registry** (`TomTextFunctions`) holds the functions a text may
call, and an application registers its own. Both are described in the
reference.

Runnable: `example/samples/resources/06_scoped_texts_example.dart`,
`example/samples/resources/07_text_language_example.dart`.

### Stems, hierarchies and sources

The resources of an application are read from **stems**: base names of a
family of files. A stem `forge_app` is read as `forge_app.json` (the
reference), then `forge_app_de.json`, then `forge_app_de_CH.json`, the last
winning; JSON and YAML are both read. A **`TomResourceHierarchy`** is an
ordered list of stems, a later stem winning (Tom Core's captions, then a
family of applications, then the application):

```dart
final hierarchy = TomResourceHierarchy(
  ['tom_default', 'forge_shared', 'forge_app'],
  source: TomResourceSource.chain([databaseSource, fileSource]),
);
final tree = await hierarchy.load(); // for TomResourceContext.current
tree.textAt('dialog.ok');
```

- **Sources** (`TomResourceSource`) answer the tree of a stem in a locale
  and the content of a file, asynchronously. `TomMemoryResourceSource` holds
  files in memory; `TomResourceSource.chain` asks several sources and takes
  the first answer, so a database can override files.
- **Context stems** follow the plain stems when a context hierarchy is set
  (`TomResourceContext.setHierarchy(['region', 'city'])`) and has values:
  `forge_app@EU`, then `forge_app@EU@Hamburg`, each with its locale chain.
- **Values that begin with `@`** are resolved when the tree is built:
  `@ref:key` (the value at another key, or the first of several that
  exists), `@file:path` (a file's text), `@tree:path` (a file's tree), the
  `...` spread and `@remove`. So are **key directives**,
  `"<name>@<path>@<stem>": <mode>`, which take a subtree in by a mode
  (spread, take one, take all, merge, deep spread; the source or this tree
  winning) and options (`only`, `except`, `rename`, `lists`, `optional`,
  `remove`), the key itself removed.
- **Deferred references**, a `@ref:` whose path holds `${…}` or `#{…}`, stay
  in the tree and are resolved at each read: a text with the read's
  parameters (`TomTextTemplate.renderText`, `TomTexts`), an object read
  (`getObject`, configuration, authorization grades) with the context
  values (`TomDeferredReference`). None existing reads as a missing key. The
  reference is [text_language.md](text_language.md#structure-of-the-resources).
- The tree is kept per locale and context path; a failure throws a
  `TomResourceStructureException` and keeps nothing.
- **Sources** that ship: `TomMemoryResourceSource` (tests, trees built in
  code), `TomFileResourceSource` (a directory, from
  `package:tom_core_kernel/tom_core_kernel_io.dart`) and, in
  `tom_core_flutter`, `TomAssetResourceSource` (a Flutter `AssetBundle`).
- **Configuration and authorization** read their stems without a locale
  chain (`localized: false`): one file per stem, one tree per context path.

#### The providers over a hierarchy

The application's providers are built over a hierarchy instead of a map:

```dart
final texts = await TomTextResourceProvider.fromHierarchy(
  TomResourceHierarchy(['tom_default', 'forge_app'], source: source),
);
TomTextResourceProvider.setAppResourceProvider(texts);

final config = await TomConfigResourceProvider.fromHierarchy(
  TomResourceHierarchy(['config', 'config_local'], source: source, localized: false),
);
TomConfigResourceProvider.setAppConfigProvider(config);
```

- **Lookups stay synchronous.** They read the tree of the current context
  when it has been built, else the application's tree.
- **A change of the application's context** (`TomResourceContext.setLocale`,
  `setTimeZone`, `setApplication`, `setHierarchy`) bumps `appResourcesRevision` at once,
  loads the new tree, and bumps it again when the tree is there. Until then
  the previous tree answers, so a screen never falls back to raw keys; a tree
  that cannot be built is logged and the previous one stays.
- **A request under its own context** (`TomResourceContext.run`) awaits
  `provider.prepare()` before it reads.
- **Texts render through the engine**; named hierarchies
  (`@{key@tom_default}`) are answered by `getHierarchyTextOrNull`, which the
  readers pass on. **Configuration values are never rendered**: a `${…}` in a
  configuration value is just characters.
- `from(map)` stays, for tests and for a bundle built in code; assigning
  `resources` replaces a hierarchy with a map.

The authorization file is read the same way:
`TomCatalogueAuthorization.loadHierarchy(['files_auth', 'forge_app_auth'],
source: source)` merges a package's file and the application's, with the
context stems of a dealer or tenant after them.

| Error key | Raised when |
| --------- | ----------- |
| `resources.source.unreadable` | a source's file cannot be read as JSON or YAML |
| `resources.source.not_a_map` | a source's file holds something other than a map |
| `resources.structure.<kind>` | a directive cannot be resolved (`TomResourceStructureException`; the kinds are listed in [text_language.md](text_language.md#values-that-begin-with-)) |

## Usage Examples

### Loading Resources from JSON Assets

```dart
import 'dart:convert';

// Call this once at startup — from main(), before runApp() in a Flutter app.
// Asset loading is asynchronous and the providers are not, so the bundles are
// awaited here and installed once they are in hand — which is also the moment
// `appResourcesRevision` moves.
//
// `readAsset` is whatever reads a named asset on the target: in Flutter
// `rootBundle.loadString`, on a server or in a script
// `(path) => File(path).readAsString()`. The kernel has no Flutter dependency,
// so it is supplied by the application rather than imported here.
Future<void> initializeResources(
  Future<String> Function(String assetPath) readAsset,
) async {
  final strings = await readAsset('assets/strings.json');
  TomTextResourceProvider.setAppResourceProvider(
    TomTextResourceProvider.from(jsonDecode(strings) as Map<String, dynamic>),
  );

  final config = await readAsset('assets/config.json');
  TomConfigResourceProvider.setAppConfigProvider(
    TomConfigResourceProvider.from(jsonDecode(config) as Map<String, dynamic>),
  );
}
```

Note what this does *not* do: it does not await inside a `loader`. `loader` is
`Map<String, dynamic> Function()` — synchronous — and that is deliberate rather
than an oversight. `getText` is synchronous, so the bundle has to be in memory
before the first read, and a constructor cannot await. An `async` closure would
return `Future<Map<String, dynamic>>`, which does not match the field type, so
`TomTextResourceProvider.load(() async => ...)` does not compile.

The rule that follows is short: **produce the map first, then install it.**
`loader` and `.load` are for bundles you can build without awaiting — a computed
map, a compiled-in constant, an already-decoded string. Everything else is
awaited in `main()` and installed with `.from(...)`, as above. The one `await`
in `initializeResources()` is the whole cost, and it buys synchronous reads
everywhere else in the application.

### Environment-Specific Configuration

```dart
void setupEnvironment(String environment) {
  final configs = {
    'dev': {
      'api': {'baseUrl': 'https://dev.api.example.com', 'debug': true},
    },
    'prod': {
      'api': {'baseUrl': 'https://api.example.com', 'debug': false},
    },
  };
  
  TomConfigResourceProvider.setAppConfigProvider(
    TomConfigResourceProvider.from(configs[environment]!),
  );
}
```

### Localization Support

```dart
class LocalizationService {
  void setLocale(String locale) {
    final localizedStrings = loadStringsForLocale(locale);
    TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from(localizedStrings),
    );
  }
  
  String translate(String key) {
    return TomTextResourceProvider.getAppResources().getText(key);
  }
}
```

### Feature Flags

```dart
class FeatureFlags {
  static bool isEnabled(String feature) {
    final config = TomConfigResourceProvider.getAppConfig();
    return config.getObjectOrNull('features.$feature') as bool? ?? false;
  }
}

// Usage
if (FeatureFlags.isEnabled('newCheckout')) {
  showNewCheckoutFlow();
} else {
  showLegacyCheckoutFlow();
}
```

## Best Practices

### 1. Initialize Early

Set up resource providers during application initialization, before any UI code attempts to access resources:

```dart
Future<void> main() async {
  // Before anything reads a resource — in a Flutter app that means before
  // runApp(), after WidgetsFlutterBinding.ensureInitialized().
  await initializeResources(readAsset);

  startApplication();
}
```

### 2. Use Hierarchical Keys

Organize resources with meaningful hierarchical keys for better maintainability:

```dart
// Good: Organized hierarchy
'screens.home.title'
'screens.home.welcomeMessage'
'errors.network.timeout'
'errors.network.noConnection'

// Avoid: Flat, unclear keys
'homeTitle'
'welcomeMsg'
'timeoutError'
```

### 3. Handle Missing Resources Gracefully

The providers return the key when a resource is not found. Use this for debugging but handle missing resources appropriately in production:

```dart
String getRequiredText(String key) {
  final resources = TomTextResourceProvider.getAppResources();
  final value = resources.getText(key);
  
  if (value == key) {
    // Log missing resource in development
    assert(() {
      print('Warning: Missing resource key: $key');
      return true;
    }());
  }
  
  return value;
}
```

### 4. Type Safety for Configuration

Read configuration through one typed helper rather than casting at each call
site — the helper is the single place the absent-key and wrong-type cases are
decided:

```dart
T getConfig<T>(String key, T defaultValue) {
  final value = TomConfigResourceProvider.getAppConfig().getObjectOrNull(key);
  return value is T ? value : defaultValue;
}

// Usage
final timeout = getConfig<int>('api.timeout', 5000);
final debugMode = getConfig<bool>('debug.enabled', false);
```

The `is T` test rather than `as T?` because it also absorbs a *configured* value
of the wrong type. Which of the two you want is a real choice: `as T?` lets a
`"thirty seconds"` in the config file fail loudly at startup, while `is T`
quietly uses the default. Prefer `as T?` for settings a broken value would make
the application misbehave with, and `is T` for genuinely optional tuning knobs.

### 5. Avoid Reloading in Production

The singleton pattern means resources are loaded once. If you need to update resources at runtime (e.g., for locale changes), explicitly set a new provider:

```dart
void updateLocale(String newLocale) {
  final newResources = loadResourcesForLocale(newLocale);
  TomTextResourceProvider.setAppResourceProvider(
    TomTextResourceProvider.from(newResources),
  );
}
```

## Architecture Notes

### Singleton Pattern

Both providers use the singleton pattern with an explicit bootstrap. `setAppResourceProvider()` / `setAppConfigProvider()` install the instance; `getAppResources()` / `getAppConfig()` return it for all subsequent calls, and throw if the install never happened. See [Bootstrap](#bootstrap).

### Hierarchical Access

Resources support dot-notation access (e.g., `'app.settings.theme'`) through the
`lookupObjectInTree` function from the JSON utilities module. This allows for
organized, nested resource structures.

#### What a segment can descend into

Only a `Map` whose keys are **all Strings**. The check is against the runtime
keys, not the declared type, so a `Map<String, String>` and a
`Map<dynamic, dynamic>` holding String keys both traverse. Two shapes that JSON
produces routinely do not:

| Shape | Path *through* it | Reachable as a terminal value |
|-------|-------------------|-------------------------------|
| `List` | ✗ — `'items.0'` does not index it | ✓ `getObject('items')` |
| `Map` with any non-String key | ✗ — `'byCode.1'` cannot reach into a `Map<int, String>` | ✓ `getObject('byCode')` |

Only the path *through* these is closed; the last segment is never descended
into, so both values come back intact when you ask for them whole. **A list is
therefore read by fetching it and indexing in Dart:**

```dart
final config = TomConfigResourceProvider.getAppConfig();

// Dotted paths stop at the list — 'rateLimits.0.endpoint' would miss.
final rateLimits = config.getObjectOrNull('limits.rateLimits') as List? ?? [];
final firstEndpoint = (rateLimits.first as Map)['endpoint'];
```

Note the failure mode: a path into a list or an int-keyed map misses
**silently**. The tree walk fails, the flat-key lookup finds nothing, and the
fallback echoes the key — so `getText('items.0.label')` renders the literal text
`items.0.label` in the UI, with no error raised anywhere. If a dotted path is
rendering as itself, check the shape of what it walks through before assuming
the key is missing.

#### A literal dotted key, and the same key in both shapes

A dotted key is first tried as a path through nested maps, then as a literal
flat key, so a bundle exported flat — `{'screens.home.title': 'Home'}` — reads
exactly like a nested one. The tree answers when it can. The one exception is
the text family: when the tree walk lands on a value that is not a String, the
text accessors go on to the flat key and surface a String found there, where
the object accessors take the tree's value as final.

That exception only matters for a bundle that holds **the same key in both
shapes** — a nested path *and* a literal flat key — which no bundle means to
do: it is a nested bundle partly flattened by tooling, or two bundles merged.
Such a key has two answers, and the accessors pick one without anything on
screen saying so:

```dart
final provider = TomTextResourceProvider.from({
  'a': {'b': 5},
  'a.b': 'flat literal',
});
provider.getText('a.b');   // 'flat literal' — the tree holds an int
provider.getObject('a.b'); // 5 — the families disagree about one key

// With {'a': {'b': 'tree'}, 'a.b': 'flat'} both answer 'tree', and the flat
// entry is dead text.
```

A missing key at least renders as its own name; this renders plausible text.
So the resolvers report it: when a dotted key resolves through the tree and the
bundle also holds it as a flat key, `tomLog.warn` names the key — once per key
per bundle, so a label read in every frame logs once, and a newly installed
bundle reports afresh. It is on in every build, since a mis-shaped bundle in
production renders wrong text just the same. The remedy is to keep one shape
for the key.

### What the silence covers

Only lookup outcomes. `lookupObjectInTree` reports an absent key or an interior
segment with no subtree as `found: false`, and nothing is caught around the
walk, so every `Error` subtype travels out of the accessor untouched. The walk
does not throw for a miss because a miss is the commonest answer a provider
gives — a widget probes a key for every optional colour, style and text — and
a thrown exception renders a stack trace, which under `flutter test`'s
stack-chaining zone costs a two-hundred-widget screen about seventy seconds of
build.

The distinction matters because the lenient fallback is the *designed* answer
for a genuine miss, so anything folded into it becomes indistinguishable from
one. An `Error` is a programming fault, not a lookup outcome; absorbing one
would render the fault as the key's own text, with no exception, no log line and
nothing to grep for. Propagating it is the only signal available, so a lookup
that raises an `Error` raises it at the call site rather than returning a
placeholder.

---

## Dependencies

| Dependency | Kind | Imported by | For |
| ---------- | ---- | ----------- | --- |
| `dart:async` | dart | `tom_resource_context.dart`, `tom_resource_hierarchy.dart`, `tom_resource_provider.dart`, `tom_text_formats.dart` | `Zone` and `runZoned`, which carry a request's context values; `unawaited` for the date data, which loads at once, for the cache of built trees, and for a provider's tree loaded after a context change |
| `dart:convert` | dart | `tom_resource_source.dart`, `tom_text_functions.dart` | `jsonEncode` and `utf8` for the `json` and `cutBytes` functions; `jsonDecode` for a source's JSON files |
| `dart:io` | dart | `tom_file_resource_source.dart` | reading resource files from a directory; the library is exported only from `tom_core_kernel_io.dart`, so the platform-neutral barrel and the user-interface surface do not reach it |
| `intl` | package | `tom_text_formats.dart` | the locale data of the `number`, `currency`, `percent`, `date`, `time` and `dateTime` functions |
| `meta` | package | `tom_resource_context.dart`, `tom_resource_provider.dart`, `tom_text_functions.dart`, `tom_text_template.dart` | `@visibleForTesting` only; no runtime behaviour |
| `timezone` | package | `tom_text_formats.dart` | `TZDateTime`, the value `zone` and `now` answer: an instant shown in a zone |
| `tom_basics` | package | `device_time_zone.dart`, `tom_resource_provider.dart`, `tom_text_functions.dart` | `tomLog`, for the one warning the resolvers emit — a key held in both shapes; see [A literal dotted key](#a-literal-dotted-key-and-the-same-key-in-both-shapes); `tomNow` / `tomSystemNow`, the clocks its time reads go through (the device's zone is sampled at `tomNow`) |
| `yaml` | package | `tom_resource_source.dart` | reading a source's YAML files (`forge_app.yaml`, `@tree:address.yaml`) |
| [json](../json/json.md) | module | `tom_resource_hierarchy.dart`, `tom_resource_provider.dart` | `lookupObjectInTree`, the tree walk behind every dotted-path lookup; `mergeMapsOneSided` and `deepCopyJsonTree` (with its cycle check), which a hierarchy merges and copies its trees with |
| [little_things](../little_things/little_things.md) | module | `tom_resource_provider.dart`, `tom_text_template.dart` | `TomException`, the base of `TomResourceException` |
| [observable](../observable/observable.md) | module | `tom_resource_provider.dart`, `tom_text_formats.dart`, `tom_text_template.dart` | it is what carries a bundle change to everything derived from the bundle, so a locale switch reaches bound widgets at all; `TomObject` and `TomClass`, which a text reads as their values; and, through it, `tomReflector`, to read a member of a reflected object (`${order.total}`) |
| [scope_ids](../scope_ids/scope_ids.md) | module | `tom_texts.dart` | `TomScope`: the scope a `TomTexts` captures, and `TomScope.joinPath`, the rule its paths are built by |
| [timezoned](../timezoned/timezoned.md) | module | `device_time_zone.dart`, `tom_resource_context.dart`, `tom_text_formats.dart` | `TomTimezoned` and its variants, shown in the reader's zone or (`zone:own`) their own, and `TomTimezone`, the zones `setTimeZone` checks, `zone` and `now` look up and `tomDeviceTimeZone` matches against the local time |
