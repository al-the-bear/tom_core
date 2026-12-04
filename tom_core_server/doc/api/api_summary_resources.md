# Tom Core Server API Reference: Resources Module

Locale-aware text resolution for the server: one `TomTextResourceProvider` per
locale, plus the rule for picking one from the recipient's language rather than
the process's.

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomResourceLocaleException](#tomresourcelocaleexception)
  - [TomTextLocale](#tomtextlocale)
  - [TomLocalizedTextResources](#tomlocalizedtextresources)
- [Global Functions and Constants](#global-functions-and-constants)

## Overview

Source: `lib/src/tomserver/resources/localized_text_resources.dart`.

The kernel's `TomTextResourceProvider` holds one bundle and is swapped when the
user's language changes — correct on a client, wrong on a server, which renders
for many users in many languages concurrently. This module makes the locale an
argument instead of ambient state, and adds nothing else: the dot-notation walk,
the flat-key fallback and the String check all remain the provider's, so a key
resolves identically in a bundle whether the client or the server reads it.

`TomTextLocale` is a normalised language/country pair — case-folded, accepting
both `de_AT` and `de-AT`, and derivable from a `TomPrincipal`.
`TomLocalizedTextResources` maps locale tags to providers and resolves a key
along a fallback chain (exact tag, bare language, then the default locale's
chain) **per key**, so a half-translated bundle serves what it has and falls
through for the rest. A miss answers `null` rather than echoing the key: the
provider's key-as-fallback is right on a screen and unacceptable in a subject
line, so the caller decides how loudly to fail. `TomResourceLocaleException`
reports a locale that cannot be formed.

## Class Hierarchy

```
TomServerException  (little_things)
    └── TomResourceLocaleException

TomTextLocale
TomLocalizedTextResources
```

## Classes

### TomResourceLocaleException

Raised when a locale cannot be formed from what a caller supplied. Never
client-visible: the malformed value came from configuration or a user record, and
quoting it back to a browser describes the deployment rather than the fault.
`clientThrow` is not a constructor parameter — the type adds no field and no
behaviour otherwise, so fixing that flag is the whole of what it is for, and a
parameter a caller could override would make it a default rather than a
guarantee.

- **Extends:** `TomServerException`

#### Constructors

```dart
TomResourceLocaleException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  Object? rootException,
  StackTrace? stack,
})
```

### TomTextLocale

A language, optionally narrowed by a country. Not `dart:ui`'s `Locale` (which
would drag Flutter into a server package) and not a bare `String` (which would
leave every call site to decide whether `de-AT`, `de_AT` and `DE_at` are the same
bundle — they are).

- **Extends:** none

#### Constructors

```dart
TomTextLocale(String language, [String? country])
factory TomTextLocale.parse(String tag)
factory TomTextLocale.lenient(String language, [String? country])
```

`TomTextLocale` lowercases the language, uppercases the country, and treats a
blank country as none. An empty language raises `TomResourceLocaleException`, and
so does a country that is not two letters — the alpha-2 shape is enforced, not
merely described, because the value becomes a bundle key and a key that names no
locale still falls through to the bare language, so the deployment sees plausible
text and never learns its regional bundle was unreachable.

`parse` accepts both `_` and `-` as the separator and finds the region by
**shape, not position**: BCP 47 puts an optional script before the region, so
`zh-Hans-CN` is `zh_CN` and `zh-Hans` is `zh`. Script, extlang and variant
subtags are skipped, a singleton (`en-US-x-private`) ends the search, and a
subtag that cannot be an alpha-2 region — `es-419`'s UN M.49 number among them —
leaves a bare language rather than becoming a country it is not.

`TomTextLocale.lenient` is the boundary variant: it **drops** a country it cannot
use instead of refusing it, for values that arrive from a user record or a client
request where a throw would be wrong.

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `language` | `String` | ISO 639-1, lowercase. |
| `country` | `String?` | ISO 3166-1 alpha-2, uppercase; `null` when the locale names only a language. Enforced by the constructor. |
| `tag` | `String` | The bundle key: `de` or `de_AT`. |
| `fallbackTags` | `List<String>` | This locale's tags from most to least specific. |
| `hashCode` | `int` | *(getter)* *(override)* Derived from `tag`, so equal locales hash alike — `de-AT`, `de_AT` and `DE_at` reach the same bucket as well as comparing equal. |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `fromPrincipal` | `static TomTextLocale? fromPrincipal(TomPrincipal principal)` | The locale to render for a principal, or `null` when it names none. The stored `language`/`country` wins over the device's `clientLanguage`/`clientCountry`. Read leniently — the record's country is client-supplied. |
| `operator ==` / `hashCode` | — | Equality is by `tag`, so a locale can key a bundle map. |
| `toString` | `String toString()` | The `tag`, not a debug rendering — so `'$locale'` in a log line or an exception message names the exact bundle key that was looked up. Listed where other summaries omit `toString`, because here the *value* is API: a reader who assumes `Instance of 'TomTextLocale'` either writes `.tag` at every interpolation or stops interpolating and loses the diagnostic. |

### TomLocalizedTextResources

One `TomTextResourceProvider` per locale, plus the rule for picking one.

- **Extends:** none

#### Constructors

```dart
factory TomLocalizedTextResources({
  required Map<String, Map<String, dynamic>> bundles,
  required TomTextLocale defaultLocale,
})

TomLocalizedTextResources.ofProviders({
  required Map<String, TomTextResourceProvider> bundles,
  required TomTextLocale defaultLocale,
})
```

The default constructor builds providers from raw resource maps keyed by locale
tag; tags are normalised through `TomTextLocale.parse`, so `text_de-AT.yaml` and
`text_de_AT.yaml` name the same bundle. `ofProviders` takes providers that are
already constructed, for bundles loaded from a database or an asset archive.

Both **throw `TomResourceLocaleException` for a key that names no language** —
an empty or blank key, or one whose first subtag is empty (`_AT`). The check
lives in `ofProviders`, which the factory delegates to, so both paths carry it.
Every other key parses: `parse` finds the region by shape and drops what cannot
be one, so `es-419` and `en_XX` normalise to `es` and `en` rather than being
refused. A missing language is the one thing it cannot recover from — and since
keys usually come from file names, a stray `text_.yaml` becomes a bootstrap
failure whose message names a locale rather than the file that caused it.

Because keys are normalised into a map, two of them can name one locale and the
last silently wins: `{'en': …, 'en_XX': …}` yields a single `en` bundle.

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `defaultLocale` | `TomTextLocale` | The locale that answers when the requested one has nothing to say. |
| `locales` | `List<String>` | The locale tags this set carries, in insertion order. |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `textOrNull` | `String? textOrNull(String key, {TomTextLocale? locale, Map<String, Object?> parameters = const {}, String? timeZone})` | The text at `key` for `locale`, with `${name}` parameters substituted and its dates shown in `timeZone` (else the context's zone — in a request the signed-in user's — else UTC); `null` when no bundle in the chain has the key. |
| `exists` | `bool exists(String key, {TomTextLocale? locale})` | Whether `key` resolves anywhere in the fallback chain — "will a render find something". |
| `isTranslated` | `bool isTranslated(String key, TomTextLocale locale)` | Whether `key` is in that locale's **own** bundle, un-chained — "did somebody write this translation". |
| `hasLocale` | `bool hasLocale(TomTextLocale locale)` | Whether a bundle exists for the locale's **exact** tag — "did this deployment ship this bundle". |
| `resolveLocale` | `TomTextLocale? resolveLocale(TomTextLocale? locale)` | The locale a lookup would read from, following the fallback chain; `null` when the chain reaches no bundle — which, since every chain ends with the default locale's tags, means the default locale itself is not carried. |
| `substitute` | `static String substitute(String template, Map<String, Object?> parameters)` | Renders a template in the kernel's text language (`${name}`). A `null` value counts as absent, so its placeholder is left as written rather than rendered as the word `null`. Exposed so text from elsewhere is substituted the same way. |
| `resolve` | `static TomLocalizedTextResources? resolve()` | The bundle set this deployment installed, or `null`. Nullable with no fallback: an empty default would render every message blank. |

## Global Functions and Constants

None — this module exposes no top-level functions or constants.
