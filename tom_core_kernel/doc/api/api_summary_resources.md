# Tom Core Kernel API Reference: Resources Module

Singleton-based resource management for application text and configuration, with
hierarchical dot-notation key access and explicit bootstrap from JSON maps or
loader functions.

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomResourceException](#tomresourceexception)
  - [TomTextResourceProvider](#tomtextresourceprovider)
  - [TomConfigResourceProvider](#tomconfigresourceprovider)
  - [TomTexts](#tomtexts)
  - [TomTextTemplate](#tomtexttemplate)
  - [TomTextTemplateException](#tomtexttemplateexception)
  - [TomTextPolicy](#tomtextpolicy)
  - [TomTextFinding](#tomtextfinding)
  - [TomTextSanitized](#tomtextsanitized)
  - [TomTextFunctions](#tomtextfunctions)
  - [TomTextFunctionContext](#tomtextfunctioncontext)
  - [TomPluralRules](#tompluralrules)
  - [TomResourceContext](#tomresourcecontext)
  - [TomTextScriptEvaluator](#tomtextscriptevaluator)
  - [TomTextScriptScope](#tomtextscriptscope)
  - [TomResourceSource](#tomresourcesource)
  - [TomMemoryResourceSource](#tommemoryresourcesource)
  - [TomChainedResourceSource](#tomchainedresourcesource)
  - [TomFileResourceSource](#tomfileresourcesource)
  - [TomResourceDocument](#tomresourcedocument)
  - [TomResourceFile](#tomresourcefile)
  - [TomResourceHierarchy](#tomresourcehierarchy)
  - [TomDeferredReference](#tomdeferredreference)
  - [TomResourceTree](#tomresourcetree)
  - [TomResourceStructureException](#tomresourcestructureexception)
- [Loading from an Asynchronous Source](#loading-from-an-asynchronous-source)
- [Global Functions and Constants](#global-functions-and-constants)

## Overview

Sources: `lib/src/tombase/resources/tom_file_resource_source.dart`,
`lib/src/tombase/resources/device_time_zone.dart`,
`lib/src/tombase/resources/tom_resource_context.dart`,
`lib/src/tombase/resources/tom_resource_hierarchy.dart`,
`lib/src/tombase/resources/tom_resource_provider.dart`,
`lib/src/tombase/resources/tom_resource_source.dart`,
`lib/src/tombase/resources/tom_text_functions.dart`,
`lib/src/tombase/resources/tom_text_template.dart`,
`lib/src/tombase/resources/tom_texts.dart`.

`TomFileResourceSource` is exported from `package:tom_core_kernel/tom_core_kernel_io.dart`, the
library of what needs `dart:io`.

This module provides two process-wide singleton providers. `TomTextResourceProvider`
stores and retrieves text-based resources (localized strings, UI labels, error
messages) as well as arbitrary object values (TextStyles, Colors, and other
non-String UI values) for unified resource management. `TomConfigResourceProvider`
stores and retrieves configuration values such as API endpoints, feature flags,
and timeouts. Both support flat keys and hierarchical dot-notation paths (e.g.
`app.title`), deferred loading through an optional `loader` function, and
direct initialization from a map. When a key is missing, the getters return the
key itself as a fallback (or `null` for the `*OrNull` variants) to help identify
missing resources during development.

"Missing" includes a key that is **present in the bundle and holds `null`** —
the common case being JSON emitted by translation tooling for an untranslated
string. Every accessor on both providers collapses it onto absence: `exists` and
`existsObject` report `false`, the `*OrNull` accessors return `null`, and
`getText` / `getObject` echo the key. There is no third state to report it with,
so a caller that needs the distinction reads `provider.resources` directly —
`containsKey` for a flat key, `lookupObjectInTree` for a dotted path (it reports
a present null as `found: true` and an absent key as `found: false`).

A dotted key is tried as a path first and as a literal flat key second; the
text accessors also fall through to the flat key when the path lands on a
non-String, where the object accessors take the path's value as final. A bundle
holding **one key in both shapes** can therefore answer the two families
differently, so the resolvers `tomLog.warn` once per such key per bundle,
naming it.

A dotted path descends only through a `Map` whose keys are **all Strings** —
tested against the runtime keys, not the declared type, so `Map<String, String>`
and a String-keyed `Map<dynamic, dynamic>` both traverse. A `List` does not
(`'items.0'` is not an index), and neither does a `Map` holding any non-String
key (`'byCode.1'` cannot reach into a `Map<int, String>`). Both are still
reachable as *terminal* values — the last segment is never descended into — so a
list is read by fetching it whole and indexing in Dart. A path through either
misses silently, echoing the key back like any other miss.

Both singletons are installed explicitly, before anything reads them:
`getAppResources` and `getAppConfig` throw
`resources.text_provider.not_installed` / `resources.config_provider.not_installed`
rather than creating a provider on first access. That is what makes
`appResourcesRevision` trustworthy — every installed bundle went through the one
call that bumps it. An application with no bundle installs an empty one.

## Class Hierarchy

```text
TomBaseException
  └── TomException
        └── TomResourceException
              └── TomResourceStructureException

TomTextResourceProvider

        └── TomTextTemplateException

TomConfigResourceProvider

TomTexts

TomTextTemplate

TomTextPolicy

TomTextFinding

TomTextSanitized

TomTextFunctions

TomTextFunctionContext

TomPluralRules

TomResourceContext

TomTextScriptEvaluator   (interface)

TomTextScriptScope

TomResourceSource   (abstract)
  ├── TomMemoryResourceSource
  ├── TomChainedResourceSource
  └── TomFileResourceSource   (tom_core_kernel_io.dart)

TomResourceDocument

TomResourceFile

TomResourceHierarchy

TomResourceTree
```

## Classes

### TomResourceException

Thrown when the providers are used outside their contract — currently one
condition on each: a lookup before a bundle was installed.

| Key | Raised by | Condition |
| --- | --------- | --------- |
| `resources.text_provider.not_installed` | `TomTextResourceProvider.getAppResources` | No text bundle installed. |
| `resources.config_provider.not_installed` | `TomConfigResourceProvider.getAppConfig` | No configuration bundle installed. |

### TomTextResourceProvider

A singleton provider for text resources (localized strings, UI labels, error
messages) that also supports retrieval of arbitrary object values via
`existsObject`/`getObject`. Singleton access is via `getAppResources`; values
are looked up by flat keys or dot-notation paths.

The bundle is a `Map<String, dynamic>` and holds values of any type — "text"
names the purpose, not the value type, and the object family is what keeps
look-and-feel values (TextStyles, Colors) in the same bundle as the strings they
style. Note that the String family reports a non-String value as *absent*:
`getText` on a Color echoes the key back, so such values are read with
`getObject`/`getObjectOrNull`. A non-String value does not belong in
`TomConfigResourceProvider` on account of its type; see that class for the axis
the two providers actually differ on.

#### Constructors

```dart
TomTextResourceProvider()
TomTextResourceProvider.load(Map<String, dynamic> Function() loader)
TomTextResourceProvider.from(Map<String, dynamic> resources)
```

#### Static Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `loader` | `Map<String, dynamic> Function()?` | Optional loader consulted by the default constructor — *every* construction, not just the singleton's. Declares how to build a bundle; setting it installs nothing, and it stays set until something assigns `null`, so later locally-scoped providers are populated from it too. Synchronous by design — see [Loading from an asynchronous source](#loading-from-an-asynchronous-source). |
| `appResourcesRevision` | `TomInt` | Observable revision counter, incremented whenever the installed bundle changes. Observe it to re-derive text computed from the bundle (see `TomObservableEnum`). |
| `isAppResourceProviderInstalled` | `bool` | Whether a text provider is installed (static getter). Asks without throwing or logging — `getAppResources` throws an exception that logs itself as an error, because reading before the install is a bootstrap bug and asking is not. For code that installs an empty bundle when the application brought none, or falls back to built-in wording. |

#### Static Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `setAppResourceProvider` | `static void setAppResourceProvider(TomTextResourceProvider provider)` | Installs `provider` as the application-wide text resource provider and bumps `appResourcesRevision`. |
| `getAppResources` | `static TomTextResourceProvider getAppResources()` | Returns the installed application-wide provider. Throws `TomResourceException` (`resources.text_provider.not_installed`) if `setAppResourceProvider` has not run. |
| `notifyAppResourcesChanged` | `static void notifyAppResourcesChanged()` | Bumps `appResourcesRevision`. Call after mutating the installed provider's `resources` map in place. A manual contract by design: `resources` hands out the live map, because a read-only view would either leave nested values writable or, as a deep copy, drop the element type of stored collections. |
| `clearAppResourceProvider` | `@visibleForTesting static void clearAppResourceProvider()` | Returns the process to the un-bootstrapped state. Does not bump `appResourcesRevision` — there is no bundle left for observers to re-derive from. |
| `fromHierarchy` | `static Future<TomTextResourceProvider> fromHierarchy(TomResourceHierarchy hierarchy, {TomResourceContext? context})` | A provider over `hierarchy`, with the tree of `context` (default: the current one) loaded. Lookups read the tree of the current context when it has been built, else the application's. A change of the application's context loads the new tree and bumps `appResourcesRevision` once it is there; a request under a context of its own awaits `prepare` first. |
| `contextChanged` | `@internal static void contextChanged()` | Called by `TomResourceContext` when the application's context changed: bumps `appResourcesRevision`, and the installed text and configuration providers over hierarchies load the new context's tree (the text provider announcing it again); a tree that fails is logged and the previous one stays. |

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `resources` | `Map<String, dynamic>` | The map containing all text resources, possibly nested for dot-notation access; for a provider over a hierarchy, the tree of the current context. Assigning a new map replaces the hierarchy and, on the *installed* provider, bumps `appResourcesRevision`; in-place mutation cannot be detected. |
| `hierarchy` | `TomResourceHierarchy?` | The hierarchy the provider reads, or `null` for one built from a map. |
| `tree` | `TomResourceTree?` | The tree the lookups read now, or `null` for one built from a map. |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `exists` | `bool exists(String s)` | Whether a String value exists at path `s` (flat key or dot path). |
| `existsObject` | `bool existsObject(String s)` | Whether any value (String or non-String UI value) exists at path `s`. |
| `getObject` | `Object getObject(String s)` | Returns the value at path `s` (any type), or the key `s` itself if not found. |
| `getObjectOrNull` | `Object? getObjectOrNull(String s)` | Returns the value at path `s` (any type), or `null` if not found. |
| `getText` | `String getText(String s)` | Returns the String value at path `s`, or the key `s` itself if not found. |
| `getTextOrNull` | `String? getTextOrNull(String s)` | Returns the String value at path `s`, or `null` if not found. |
| `getHierarchyTextOrNull` | `String? getHierarchyTextOrNull(String key, String stem)` | The text at `key` of the named hierarchy `stem` (`@{key@stem}`), or `null`; always `null` for a provider built from a map. The readers (`TomTexts`, `TomCtr`, the engine's default) pass it as `hierarchyLookup`. |
| `prepare` | `Future<TomResourceTree?> prepare({TomResourceContext? context})` | Loads the tree for `context` (default: the current one), so lookups under it read it; `null` for a provider built from a map. Throws `TomResourceStructureException` for a tree that cannot be built. |

### TomConfigResourceProvider

A singleton provider for configuration values (API endpoints, feature flags,
timeouts, and other settings). Singleton access is via `getAppConfig`; values
are looked up by flat keys or dot-notation paths.

Both providers hold values of any type, so the choice between them is one of
purpose, not of value type: this one is for how the application is *set up*,
`TomTextResourceProvider` for what the user *sees*. The consequences are that
configuration is not rendered, so it has no revision counter to observe, and
that its three accessors are a strict subset of the text provider's six.

**No revision, by design.** Configuration is installed at bootstrap and captured
by its consumers when they are built — a declared client setting takes its
baseline at declaration, a `TomProperty` at construction — so a counter would
notify nothing that could act on it. `setAppConfigProvider` therefore announces
nothing, and deliberately does not bump the text provider's
`appResourcesRevision`. Replacing the provider later is allowed: every read after
the call answers from the new one, while a value captured before it keeps its
old value, so an application that swaps configuration at a session boundary —
a per-user bundle after sign-in — rebuilds what depends on it itself.

Values are `Object`, so reading one usually means casting it. Cast
`getObjectOrNull`, not `getObject`: `getObject` echoes the key back as a
`String` when the key is absent, so `getObject('api.timeout') as int` throws on
exactly
the case the lenient fallback exists to survive — and `as int?` throws with it,
because the echoed key is a non-null `String`.

#### Constructors

```dart
TomConfigResourceProvider()
TomConfigResourceProvider.load(Map<String, dynamic> Function() loader)
TomConfigResourceProvider.from(Map<String, dynamic> resources)
```

#### Static Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `loader` | `Map<String, dynamic> Function()?` | Optional loader consulted by the default constructor — *every* construction, not just the singleton's. Declares how to build a bundle; setting it installs nothing, and it stays set until something assigns `null`, so later locally-scoped providers are populated from it too. Synchronous by design — see [Loading from an asynchronous source](#loading-from-an-asynchronous-source). |
| `isAppConfigProviderInstalled` | `bool` | Whether a configuration provider is installed (static getter); asks without throwing or logging, where `getAppConfig` throws. |

#### Static Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `setAppConfigProvider` | `static void setAppConfigProvider(TomConfigResourceProvider provider)` | Installs `provider` as the application-wide configuration provider. Announces nothing — no configuration revision exists, and `appResourcesRevision` is not bumped; reads after the call see the new provider, values captured earlier do not. |
| `clearAppConfigProvider` | `@visibleForTesting static void clearAppConfigProvider()` | Returns the process to the un-bootstrapped state. |
| `getAppConfig` | `static TomConfigResourceProvider getAppConfig()` | Returns the installed application-wide provider. Throws `TomResourceException` (`resources.config_provider.not_installed`) if `setAppConfigProvider` has not run. |
| `fromHierarchy` | `static Future<TomConfigResourceProvider> fromHierarchy(TomResourceHierarchy hierarchy, {TomResourceContext? context})` | A provider over `hierarchy` (typically `localized: false`), with the tree of `context` loaded; chosen per context as for the text provider. A change of the application's context loads the new tree; nothing is announced. |

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `resources` | `Map<String, dynamic>` | The map containing all configuration values, possibly nested for dot-notation access; for a provider over a hierarchy, the tree of the current context. Assigning a map replaces the hierarchy. Values are never rendered as texts. |
| `hierarchy` | `TomResourceHierarchy?` | The hierarchy the provider reads, or `null` for one built from a map. |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `prepare` | `Future<TomResourceTree?> prepare({TomResourceContext? context})` | Loads the tree for `context` (default: the current one); `null` for a provider built from a map. |
| `exists` | `bool exists(String s)` | Whether any value exists at path `s` (flat key or dot path). |
| `getObject` | `Object getObject(String s)` | Returns the value at path `s` (any type), or the key `s` itself — **as a `String`** — if not found. A direct `as int` therefore throws on a miss, and so does `as int?`. |
| `getObjectOrNull` | `Object? getObjectOrNull(String s)` | Returns the value at path `s` (any type), or `null` if not found. The accessor to cast: `getObjectOrNull('api.timeout') as int? ?? 5000`. |

### TomTexts

The texts of a component that is no widget (a service, a controller, a module,
code of a pure-Dart package), read under the scope it was constructed in. A
widget reads its texts under its scope path and its `tomId`; code that is no
widget holds a `TomTexts`, constructed inside the scope the application mounts
the component under. The scope is captured once; the provider is read at every
lookup, so a text follows a language switch. Texts are rendered in the text
language (`TomTextTemplate`), with the text's full path as its key.

```dart
final texts = TomScope.withScope('files', () => TomTexts());
texts.text('rename.doneMessage', params: {'from': 'a', 'to': 'b'});
// reads files.rename.doneMessage: "Renamed ${from} to ${to}." -> "Renamed a to b."
```

#### Constructors

```dart
TomTexts([TomScope? scope, TomTextResourceProvider? provider])
```

`scope` defaults to `TomScope.current`; `provider` to the application's
provider, looked up at each read (`getAppResources`, which throws
`TomResourceException` while none is installed).

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `scope` | `TomScope` | The scope the texts are read under. |
| `provider` | `TomTextResourceProvider` | The provider a lookup reads. |
| `scopePath` | `String` | The scope's path (`workbench.explorer`; empty at the root scope). |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `path` | `String path(String id)` | The full resource path of `id` under the scope, by `TomScope.joinPath`. |
| `text` | `String text(String id, {Map<String, Object?>? params, String Function(Object? value)? valueToText})` | The text of `id`, rendered with `params`; a missing text is its full path. |
| `textOrNull` | `String? textOrNull(String id, {Map<String, Object?>? params, String Function(Object? value)? valueToText})` | The text of `id`, rendered with `params`, or `null` when there is none. |
| `count` | `String count(String id, num count, {Map<String, Object?>? params, String Function(Object? value)? valueToText})` | A count text: the entry of `id` named `zero` when `count` is 0 and there is one, else after the plural form of `count` in the current language, else `other`; rendered with `params` and `count`. With no entry, the full path. |
| `exists` | `bool exists(String id)` | Whether a text exists for `id`. |
| `run` | `T run<T>(T Function() body)` | Runs `body` in the scope, so what it constructs is under the same scope. |

### TomTextTemplate

A text of the resource language, parsed once. The language — `${name}`
parameters, `#{name}` context values, `@{key}` imports, `${x|function}`,
`%{if}` / `%{for}`, the reserved `={ }` and `!{ }` — is described in
[`doc/resources/text_language.md`](../resources/text_language.md).

#### Constructors

```dart
factory TomTextTemplate.parse(String source)
```

Parses `source`, or answers the template kept from the last time. Throws a
`TomTextTemplateException` for a text that is not well formed.

#### Static Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `scriptEvaluator` | `TomTextScriptEvaluator?` | The evaluator of `!{ … }` markers, or `null` when the application has none. |
| `rawPrefix` | `static const String` | `@raw:`: a text that begins with it is delivered without it, unrendered. |
| `referencePrefix` | `static const String` | `@ref:`: a reference. One left in a built tree is deferred (markers in its path) and is resolved at each read. |

#### Static Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `renderText` | `static String renderText(String source, {String? key, Map<String, Object?>? params, TomTextLookup? lookup, TomTextHierarchyLookup? hierarchyLookup, TomResourceContext? context, String? language, String? country, String Function(Object? value)? valueToText, TomTextPolicy? policy})` | Parses `source` (once) and renders it. A text without a marker is answered as it is; a raw text (`@raw:…`) as the text after its prefix. With `policy`, a marker it does not allow throws `forbidden_marker`. |
| `renderTextOrNull` | `static String? renderTextOrNull(String source, {String? key, Map<String, Object?>? params, TomTextLookup? lookup, TomTextHierarchyLookup? hierarchyLookup, TomResourceContext? context, String? language, String? country, String Function(Object? value)? valueToText, TomTextPolicy? policy})` | As `renderText`, but null for a reference (`@ref:…`) none of whose alternatives exists, where `renderText` answers `key`: what a reader answering null for a missing text renders with. |
| `referenceTargets` | `static List<({String key, String? stem})> referenceTargets(String reference, {String? key, Map<String, Object?> params = const {}, TomResourceContext? context})` | The keys a reference names, in order, built from `params` and the context's values; an alternative a missing value is built from is left out. Relative alternatives are relative to `key`. |
| `renderRestricted` | `static String renderRestricted(String text, {Map<String, Object?>? params, TomTextPolicy policy = TomTextPolicy.userText, Map<String, Object?>? contextValues, TomResourceContext? context, String? language, String? country, String Function(Object? value)? valueToText})` | Renders any string under `policy` without the resource system (no lookup). `contextValues` are laid over `context` (default `TomResourceContext.current`). |
| `sanitize` | `static TomTextSanitized sanitize(String text, {TomTextPolicy policy = TomTextPolicy.userText})` | `text` with every marker `policy` does not allow escaped, and the findings. A forbidden `%{if}` / `%{for}` has all its block's markers escaped; a text that does not parse is escaped whole (`malformed`); a raw text is left as it is. |
| `escape` | `static String escape(String text)` | `text` with every marker escaped: it renders as exactly `text`. |
| `isRawText` | `static bool isRawText(String source)` | Whether `source` begins with `@raw:`. |
| `isReference` | `static bool isReference(String source)` | Whether `source` begins with `@ref:`. `renderText` reads such a text as a reference: the first of its alternatives that exists, rendered with the same parameters (never under a `policy`). |
| `hasMarkers` | `static bool hasMarkers(String source)` | Whether `source` holds anything the engine reads. |
| `clearCache` | `@visibleForTesting static void clearCache()` | Forgets every parsed template. |

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `source` | `String` | The text as written. |
| `isPlain` | `bool` | Whether the text has no marker at all. |
| `isRaw` | `bool` | Whether the text is a raw text (`@raw:…`). |
| `parameterNames` | `Set<String>` | The parameters the text reads, loop variables left out. |
| `contextNames` | `Set<String>` | The context values the text reads. |
| `functionNames` | `Set<String>` | The functions the text calls. |
| `hierarchyNames` | `Set<String>` | The named hierarchies the text imports from (`@{key@tom_default}`). |
| `usesScripts` | `bool` | Whether the text holds a `!{ … }` script, which only an installed `scriptEvaluator` renders. |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `findings` | `List<TomTextFinding> findings(TomTextPolicy policy)` | What `policy` does not allow in the text, in order. |
| `render` | `String render({String? key, Map<String, Object?>? params, TomTextLookup? lookup, TomTextHierarchyLookup? hierarchyLookup, TomResourceContext? context, String? language, String? country, String Function(Object? value)? valueToText, TomTextPolicy? policy})` | Renders the text; with `policy`, a marker it does not allow throws `forbidden_marker` first. `key` is the resource key it was read from (relative imports start there, errors name it); `lookup` finds imported texts (default: the application's provider, when installed), `hierarchyLookup` those of a named hierarchy (`@{key@stem}`; without it such an import is a `hierarchy_unavailable` error); `context` defaults to `TomResourceContext.current`; `language` overrides its language and `country` its country. Another language than the context's drops the context's country unless `country` names one. Language and country are the locale numbers and dates are formatted for. |

### TomTextTemplateException

Raised when a text cannot be parsed or rendered. Its key is
`resources.text_template.<kind>`.

- **Extends:** `TomException`

| Property | Type | Description |
| -------- | ---- | ----------- |
| `kind` | `String` | One of `malformed_marker`, `unknown_directive`, `unbalanced_block`, `unknown_function`, `function_failed`, `import_cycle`, `relative_import_without_key`, `hierarchy_unavailable`, `unreadable_member`, `not_a_list`, `expression_reserved`, `script_evaluator_missing`, `forbidden_marker`. |
| `detail` | `String` | The problem in words, without the place. |
| `textKey` | `String?` | The resource key of the text, or `null` for a text rendered without one. |
| `position` | `int?` | The offset of the faulty marker in `source`. |
| `source` | `String?` | The text that could not be rendered. |

### TomTextPolicy

What a text may use when it is rendered with a policy or cleaned with
`TomTextTemplate.sanitize`. Imports, scripts and unregistered functions are
never allowed.

| Member | Signature | Description |
| ------ | --------- | ----------- |
| `userText` | `static const TomTextPolicy` | Text a user typed: plain parameters, the formatting and text functions, `%{if}` over those. Not: imports, context values, member paths, `t` / `exists` / `config` / `option`, the application's functions, scripts, `%{for}`. |
| `standalone` | `static const TomTextPolicy` | Any string without the resource system: everything but imports, the lookup functions and scripts. |
| `name` | `final String name` | `userText` or `standalone`. |
| `contextValues`, `memberPaths`, `loops` | `final bool` | Whether `#{…}`, `${a.b}` and `%{for}` are allowed. |
| `functions` | `final Set<String>?` | The functions allowed, or `null` for every registered one but `forbiddenFunctions`. |
| `forbiddenFunctions` | `final Set<String>` | Functions never allowed. |
| `allowsFunction` | `bool allowsFunction(String name)` | Whether the function is registered and allowed. |

### TomTextFinding

A marker a policy does not allow, or a text that does not parse.

| Property | Type | Description |
| -------- | ---- | ----------- |
| `kind` | `String` | `import`, `context_value`, `member_path`, `function`, `script`, `loop`, `malformed`. |
| `detail` | `String` | The finding in words (`the import @{secret}`). |
| `position` | `int` | The offset of the marker. |

### TomTextSanitized

What `TomTextTemplate.sanitize` answers.

| Property | Type | Description |
| -------- | ---- | ----------- |
| `text` | `String` | The text with every forbidden marker escaped. |
| `findings` | `List<TomTextFinding>` | What was escaped, in order. |
| `changed` | `bool` | Whether anything was escaped. |

### TomTextFunctions

The registry of the functions a text may call, as filters (`${x|upper}`),
predicates (`%{if matches(…)}`) or values. The built-in functions are listed in
the language reference.

| Static | Signature | Description |
| ------ | --------- | ----------- |
| `register` | `static void register(String name, TomTextFunction function, {bool handlesMissing = false})` | Registers `function` under `name` (an identifier), replacing a function of that name. With `handlesMissing` it is also called, as a filter, for a missing value. |
| `unregister` | `static bool unregister(String name)` | Removes the function; answers whether there was one. |
| `isRegistered` | `static bool isRegistered(String name)` | Whether a function of that name is registered. |
| `names` | `static List<String> get names` | The registered names, sorted. |
| `lookup` | `static TomTextFunction? lookup(String name)` | The function, or `null`. |
| `handlesMissing` | `static bool handlesMissing(String name)` | Whether the function is called for a missing value. |
| `reset` | `@visibleForTesting static void reset()` | Restores the built-in functions and the system clock, and forgets every other function. |
| `personNameKey` | `static const String personNameKey` | `format.personName`, the key `personName` reads its pattern from. |
| `zoneNameKey` | `static const String zoneNameKey` | `format.zoneName`: `zoneName:full` shows the text at `format.zoneName.<IANA id>`, else the IANA id. |
| `clock` | `static DateTime Function() clock` | Where `now` reads the current time; `DateTime.now` unless an application or a test sets another. |

### TomTextFunctionContext

What a `TomTextFunction` knows about the text that calls it.

| Member | Signature | Description |
| ------ | --------- | ----------- |
| `key` | `final String? key` | The resource key of the text that is rendered, or `null`. |
| `params` | `final Map<String, Object?> params` | The parameters the code passed. |
| `context` | `final Map<String, Object?> context` | The context values. |
| `language` | `final String language` | The language the text is rendered for. |
| `country` | `final String? country` | The country the text is rendered for (`CH`), or `null`. |
| `locale` | `String get locale` | The locale numbers and dates are formatted for: `de_CH`, or the language alone. |
| `text` | `String text(Object? value)` | `value` as the text it is shown as. |
| `textAt` | `String? textAt(String key, {Map<String, Object?>? params})` | The text at another key, rendered with the same parameters (or with `params`), or `null`. |

### TomPluralRules

The plural form a count takes in a language, by the CLDR plural rules.

| Static | Signature | Description |
| ------ | --------- | ----------- |
| `forms` | `static const List<String> forms` | `zero`, `one`, `two`, `few`, `many`, `other`. |
| `languages` | `static List<String> get languages` | The languages the table has a rule for. |
| `formsOf` | `static List<String> formsOf(String language)` | The forms a count text of that language needs; `one` and `other` for a language without a rule. |
| `categoryOf` | `static String categoryOf(Object? count, String language)` | The form of `count` (a number, or a text holding one); `other` for anything else. A whole `double` counts as the integer; a text keeps its decimal places. |

### TomResourceContext

The values every lookup can read (`#{name}` in a text): set once for an
application, or for one request in a zone.

| Member | Signature | Description |
| ------ | --------- | ----------- |
| `of` | `factory TomResourceContext.of(Map<String, Object?> values)` | A context of exactly `values`, neither the application's nor a request's. |
| `current` | `static TomResourceContext get current` | The application's values with those of every `run` around the caller laid over them. |
| `setApplication` | `static void setApplication(Map<String, Object?> values)` | Sets the application's values, replacing those set before and keeping the locale and the time zone unless `values` names them. Announces the change like a new text bundle. |
| `setLocale` | `static void setLocale(String language, [String? country])` | Sets the application's language and country. |
| `setTimeZone` | `static void setTimeZone(String? id)` | Sets the reader's time zone of the application (`Europe/Berlin`, `UTC`); `null` removes it. Throws `ArgumentError` for a zone the database does not know. Announced like `setApplication`. The hook a client calls with the device's zone and the user's choice. |
| `knownTimeZone` | `static String? knownTimeZone(String? id)` | `id` when the time-zone database knows it (`UTC` in any case, answered `UTC`), else `null`. |
| `run` | `static T run<T>(Map<String, Object?> values, T Function() body)` | Runs `body` with `values` laid over the current context, carried by the zone. |
| `setHierarchy` | `static void setHierarchy(List<String> names)` | Sets the context hierarchy for the whole process (`['region', 'city']`): the names whose values select context stems. Announced like `setApplication`. |
| `hierarchy` | `static List<String> get hierarchy` | The context hierarchy; empty until set. |
| `reset` | `@visibleForTesting static void reset()` | Forgets the application's values and the context hierarchy. |
| `values` | `final Map<String, Object?> values` | The values, by name; unmodifiable. |
| `operator []` | `Object? operator [](String name)` | The value of that name, or `null`. |
| `has` | `bool has(String name)` | Whether a value of that name is set. |
| `language` | `String get language` | The language code; `en` when none was set. |
| `country` | `String? get country` | The country code, or `null`. |
| `timeZone` | `String? get timeZone` | The reader's time zone, or `null`: the date and time functions then show UTC. |
| `contextPath` | `List<String> get contextPath` | The values of the hierarchy's names, in order, up to the first without a value (`['EU', 'Hamburg']`). |
| `languageName`, `countryName`, `timeZoneName`, `defaultLanguage` | `static const String` | `language`, `country`, `timeZone`, `en`. |

### TomTextScriptEvaluator

`abstract interface class`. Evaluates the scripts of `!{ … }` markers; an
application installs one as `TomTextTemplate.scriptEvaluator`.

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `evaluate` | `Object? evaluate(String script, TomTextScriptScope scope)` | The value of `script`; it is shown as a parameter of that value would be. |

### TomTextScriptScope

What a script may read: `key` (`String?`), `params` and `context`
(`Map<String, Object?>`), `language` (`String`).

### TomResourceSource

`abstract class`. Where resource trees and files come from, asynchronously. A
database or a remote server is a source an application writes; files on disk
and Flutter assets are sources outside the kernel.

| Member | Signature | Description |
| ------ | --------- | ----------- |
| `name` | `String get name` | The name errors use for the source. |
| `loadTree` | `Future<TomResourceDocument?> loadTree(String stem, String? locale)` | The tree of `stem` in `locale` (`de`, `de_CH`; `null` for the reference), or `null`. By default the file `<stem>[_<locale>]` with `.json`, `.yaml` or `.yml`, read through `loadFile`. |
| `loadFile` | `Future<TomResourceFile?> loadFile(String path)` | The file at `path`, or `null`. |
| `treeExtensions` | `static const List<String> treeExtensions` | `.json`, `.yaml`, `.yml`, in the order they are tried. |
| `parseTree` | `static Map<String, dynamic> parseTree(String content, String path)` | `content` as a tree: YAML for `.yaml` / `.yml`, JSON otherwise; a file that is no map or cannot be read throws a `TomResourceException` naming `path`. |
| `resolvePath` | `static String resolvePath(String from, String path)` | `path` relative to the directory of the file `from`, with `.` and `..` resolved; an absolute path is kept. |
| `chain` | `static TomResourceSource chain(List<TomResourceSource> sources)` | A source asking `sources` in order and taking the first answer. |

### TomMemoryResourceSource

Resource files held in memory, by path: a tree (`Map`) or a text (`String`,
parsed by its extension when a tree is asked for).

| Member | Signature | Description |
| ------ | --------- | ----------- |
| constructor | `TomMemoryResourceSource(Map<String, Object> files, {String name = 'memory'})` | The files, by path. |
| `put` | `void put(String path, Object content)` | Adds or replaces a file. |
| `remove` | `void remove(String path)` | Removes a file. |

### TomChainedResourceSource

Several sources asked in order; the first that has a tree or file answers.

| Member | Signature | Description |
| ------ | --------- | ----------- |
| constructor | `TomChainedResourceSource(List<TomResourceSource> sources)` | The chain, the first asked first. |
| `sources` | `final List<TomResourceSource> sources` | The sources; unmodifiable. |

### TomFileResourceSource

Exported from `package:tom_core_kernel/tom_core_kernel_io.dart`, never from the
platform-neutral barrel. Resource files under a directory: a stem
`config/app` is read as `<root>/config/app.json` (or `.yaml`, `.yml`), a file
`mails/a.tpl` as `<root>/mails/a.tpl`. An absent file is no answer (`null`);
every other failure is raised.

| Member | Signature | Description |
| ------ | --------- | ----------- |
| constructor | `TomFileResourceSource([String root = '.', String? name])` | The files under `root`; `name` defaults to `files:<root>`. |
| `root` | `final String root` | The directory paths are read relative to. |

### TomResourceDocument

A tree a source loaded: `tree` (`Map<String, dynamic>`), `file` (`String`, the
path relative `@file:` / `@tree:` values start from, and what errors name) and
`source` (`String`, the source's name).

### TomResourceFile

A file a source loaded: `content`, `path` and `source` (`String`).

### TomResourceHierarchy

An ordered list of stems read from a source and merged into one
`TomResourceTree` per locale and context path. Each stem brings its locale
chain (`<stem>`, `<stem>_<language>`, `<stem>_<language>_<COUNTRY>`), then the
context stems follow, level by level (`<stem>@EU` for every stem, then
`<stem>@EU@Hamburg`). Maps merge, a value or a list replaces, `@remove`
deletes; then the `@` directives are resolved. A failure throws a
`TomResourceStructureException` and keeps nothing.

| Member | Signature | Description |
| ------ | --------- | ----------- |
| constructor | `TomResourceHierarchy(List<String> stems, {required TomResourceSource source, bool localized = true})` | The stems, the last winning. |
| `localized` | `final bool localized` | Whether each stem is read with its locale chain. `false` reads one file per stem and builds one tree per context path whatever the locale: configuration and authorization files. |
| `stems` | `final List<String> stems` | The stems; unmodifiable. |
| `source` | `final TomResourceSource source` | Where trees and files come from. |
| `load` | `Future<TomResourceTree> load({TomResourceContext? context})` | The tree for the context's language, country and context path (default `TomResourceContext.current`); built on first use and kept. |
| `loadFor` | `Future<TomResourceTree> loadFor({required String language, String? country, List<String> contextPath = const []})` | The tree for that locale and context path; built on first use and kept. Named hierarchies are kept per locale chain. |
| `stemsFor` | `List<String> stemsFor(List<String> contextPath)` | The stems read for `contextPath`, in order. |
| `treeFor` | `TomResourceTree? treeFor({TomResourceContext? context})` | The tree for the context (default: the current one) when it has been built, else `null`: what a synchronous lookup reads. |
| `clearCache` | `void clearCache()` | Forgets every tree built, named hierarchies included. |
| `localeChain` | `static List<String?> localeChain(String language, String? country)` | `[null, language, language_COUNTRY]`, the reference first. |
| `isKeyDirective` | `static bool isKeyDirective(String key)` | Whether `key` is a key directive (`<name>@<path>@<stem>`, three non-empty parts), which the built tree does not hold. |

Besides the `@` values, a key `"<name>@<path>@<stem>"` is a **key directive**,
resolved with them: its value names a mode (`...`, `...!`, `@`, `=`, `<<`,
`<<!`, `..<<`) or is a map with `mode`, `wins`, `only`, `except`, `rename`,
`lists`, `optional` and `remove`. A `@ref:` whose path holds `${…}` or `#{…}`
is **deferred**: it stays in the tree and is resolved at each read.

### TomDeferredReference

Reads a deferred reference for an object read — a subtree, a configuration
value, an authorization grade — with the context values (an object read has no
parameters). The providers' `getObject`, `getObjectOrNull`, `existsObject` and
`TomConfigResourceProvider` read through it.

| Member | Signature | Description |
| ------ | --------- | ----------- |
| `isDeferred` | `static bool isDeferred(Object? value)` | Whether `value` is a `@ref:` text left in a built tree. |
| `resolve` | `static Object? resolve(String reference, {required String key, required Object? Function(String key, String? stem) lookup, Map<String, Object?> params = const {}, TomResourceContext? context})` | The value of the first alternative that exists through `lookup` (one that is itself deferred is followed), or null. A reference leading back to itself throws `TomResourceStructureException` (`cycle`) naming the chain. |

### TomResourceTree

A resource tree resolved for one locale and context path.

| Member | Signature | Description |
| ------ | --------- | ----------- |
| `values` | `final Map<String, dynamic> values` | The merged, resolved tree. |
| `language`, `country` | `final String language`, `final String? country` | The locale it was resolved for. |
| `contextPath` | `final List<String> contextPath` | The context path its context stems were chosen by. |
| `files` | `final List<String> files` | The files merged, in order, as `<source>:<file>`. |
| `hierarchyNames` | `Set<String> get hierarchyNames` | The named hierarchies loaded with it. |
| `valueAt` | `Object? valueAt(String key, {String? stem})` | The value at the dotted key, of the named hierarchy `stem` when given. |
| `textAt` | `String? textAt(String key, {String? stem})` | The text at the key, or `null` for no value or a value that is no text. Passed as `TomTextTemplate.render`'s `lookup` and, as `(key, stem) => tree.textAt(key, stem: stem)`, its `hierarchyLookup`. |

### TomResourceStructureException

- **Extends:** `TomResourceException`

A structural directive that cannot be resolved. Error key
`resources.structure.<kind>`.

| Property | Type | Description |
| -------- | ---- | ----------- |
| `kind` | `String` | `missing_target`, `missing_file`, `cycle`, `not_a_map`, `unreadable_file` or `malformed_directive`. |
| `detail` | `String` | The problem in words, without the place. |
| `resourceKey` | `String?` | The resource key that holds the directive (`key@stem` in a named hierarchy). |
| `file`, `source` | `String?` | The file that holds it and its source. |
| `chain` | `List<String>` | The references or files followed to get there, the first one first. |

## Loading from an Asynchronous Source

Both `loader` fields are `Map<String, dynamic> Function()` — synchronous, and
deliberately so. `getText` is synchronous, so the bundle must be in memory
before the first read, and a constructor cannot await. An `async` closure
returns `Future<Map<String, dynamic>>`, which does not match the field type, so
`TomTextResourceProvider.load(() async => ...)` does not compile.

`loader` and `.load` are therefore for bundles that can be produced without
awaiting: a computed map, a compiled-in constant, an already-decoded string.
An asynchronous source is resolved first and installed with `.from(...)`:

```dart
Future<void> initializeResources(
  Future<String> Function(String assetPath) readAsset,
) async {
  final strings = await readAsset('assets/strings.json');
  TomTextResourceProvider.setAppResourceProvider(
    TomTextResourceProvider.from(jsonDecode(strings) as Map<String, dynamic>),
  );
}
```

One `await` in `main()` buys synchronous reads at every other call site.
`tom_core_kernel` has no Flutter dependency, so the read itself comes from the
application: `rootBundle.loadString` in Flutter,
`(path) => File(path).readAsString()` on a server — the same shape either way.

## Global Functions and Constants

| Name | Declaration | Description |
| ---- | ----------- | ----------- |
| `fillTextParams` | `String fillTextParams(String text, Map<String, Object?>? params, {String Function(Object? value)? valueToText})` | `text` rendered with `params` in the text language: each `${name}` replaced by its value (shown as `valueToText` answers, default `toString()`), every other marker carried out. A parameter without a value stays as written; an inserted value is never rendered again; braces without a prefix are text. The text has no key, so it cannot import relative to itself. |
| `tomDeviceTimeZone` | `String tomDeviceTimeZone({String? Function() platformId, DateTime? now})` | The IANA id of the device's zone: the id the platform names (`platformId`; the browser's, none on a desktop or a phone) when its offsets agree with Dart's local time in every week of the year from `now` (default the framework's clock), else the first zone of the database that does, else `UTC`. The database must be set up. |
| `tomSetReaderTimeZone` | `Future<void> tomSetReaderTimeZone([String? id])` | Sets up the time-zone database and sets the reader's zone (`TomResourceContext.setTimeZone`) to `id`, by default `tomDeviceTimeZone()`: what a client awaits beside its text install, before its first widget. |
| `TomTextLookup` | `typedef TomTextLookup = String? Function(String key)` | Answers the text stored under a key, or `null`: where the engine finds imported texts. |
| `TomTextHierarchyLookup` | `typedef TomTextHierarchyLookup = String? Function(String key, String stem)` | Answers the text under a key of the named hierarchy `stem` (`@{key@tom_default}`), or `null`. |
| `TomTextFunction` | `typedef TomTextFunction = Object? Function(List<Object?> args, TomTextFunctionContext context)` | A function a text calls by name; as a filter it receives the value on its left first. |

<!-- markdownlint-configure-file {"MD024": {"siblings_only": true}} -->
