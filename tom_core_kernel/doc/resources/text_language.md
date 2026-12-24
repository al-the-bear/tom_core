# The text language of the resources

A text resource is more than a fixed string. It can take parameters, read the
context it is shown in, import other texts, choose between wordings and repeat
a part for every item of a list. This page is the reference of that language:
every marker, every function, and what a faulty text does.

The engine is `TomTextTemplate` in `tom_core_kernel`
(`lib/src/tombase/resources/tom_text_template.dart`). It is pure Dart, so a
server, a command-line tool and a Flutter application render the same text the
same way.

## Table of Contents

- [At a glance](#at-a-glance)
- [Where a text is rendered](#where-a-text-is-rendered)
- [Parameters](#parameters)
- [Context values](#context-values)
- [Imports](#imports)
- [Counts and choices](#counts-and-choices)
- [Functions](#functions)
- [Numbers, dates and time zones](#numbers-dates-and-time-zones)
  - [The reader's zone](#the-readers-zone)
- [Conditions](#conditions)
- [Repetitions](#repetitions)
- [Reserved markers](#reserved-markers)
- [Raw texts](#raw-texts)
- [Text a user typed, and any string](#text-a-user-typed-and-any-string)
- [Errors](#errors)
- [Structure of the resources](#structure-of-the-resources)
  - [Sources, stems and hierarchies](#sources-stems-and-hierarchies)
  - [The locale chain](#the-locale-chain)
  - [Values that begin with `@`](#values-that-begin-with-)
    - [Key directives](#key-directives)
    - [Deferred references](#deferred-references)
  - [Where the trees come from](#where-the-trees-come-from)
  - [Assembled at build time](#assembled-at-build-time)
- [Writing texts in Dart source](#writing-texts-in-dart-source)

---

## At a glance

A marker is **a prefix character followed by `{`**. Braces without a prefix are
ordinary text, so `{` and `}` never need escaping. A prefix written twice is the
literal: `$${` shows `${`. A value written `@raw:…` is plain text: it is
delivered without the prefix and nothing in it is read
([Raw texts](#raw-texts)).

| Marker | Meaning |
| ------ | ------- |
| `${name}` | A parameter the code passes. `${order.total}` reads into a map, a list or a reflected object. |
| `#{name}` | A value of the resource context: `#{language}`, `#{country}`, `#{stage}`. |
| `@{key}` | The text at another key, rendered with the same parameters. |
| `${x\|function:argument}` | Functions applied to a value, left to right. |
| `%{if …}` … `%{elseif …}` … `%{else}` … `%{endif}` | A part shown only when a condition holds. |
| `%{for item in ${list}}` … `%{endfor}` | A part repeated for every item of a list. |
| `={ … }` | Reserved for the expression language. |
| `!{ … }` | A script, evaluated by the application. |

```text
Dear @{salutation.${gender}, salutation.other} ${lastName},
%{if ${overdue} != 0}@{.overdue.${overdue|plural}}%{endif}
```

## Where a text is rendered

| Reader | Renders |
| ------ | ------- |
| `TomTexts.text(id, params: …)`, `textOrNull`, `count` | the text of `id` under the scope the `TomTexts` was constructed in |
| `TomCtr.text(path, suffix, params)`, `textOrNull`, `textOrFail` (`tom_flutter_ui`) | a widget's text |
| `TomLocalizedTextResources.textOrNull(key, locale: …, parameters: …)` (`tom_core_server`) | a text for one recipient's locale |
| `fillTextParams(text, params)` | a text that is already at hand and has no key |
| `TomTextTemplate.renderText(text, key: …, params: …, lookup: …)` | the engine itself |

`TomTextResourceProvider.getText` answers a text **as written**. It is the
storage; the readers above render.

A text is parsed once and kept by its wording, so rendering it again parses
nothing. A text without any marker is answered as it is.

## Parameters

`${name}` is replaced by the value the code passes for `name`, shown by its
`toString()`; an enum is shown by its name. A date is no exception: without a
date function it is shown by its `toString()`, so a text says how it wants a
date shown ([Numbers, dates and time zones](#numbers-dates-and-time-zones)).

```dart
texts.text('rename.doneMessage', params: {'from': 'a.txt', 'to': 'b.txt'});
// "Renamed ${from} to ${to}."  ->  "Renamed a.txt to b.txt."
```

- **A parameter without a value stays as written.** A parameter the code did
  not pass, or passed as `null`, leaves `${name}` in the text, where it is seen
  while developing and by whoever proof-reads a mail. Use `default` to show
  something else: `${note|default:'—'}`.
- **An inserted value is never rendered again.** A value that itself holds a
  marker is shown as it is.
- **A path reads into a value:** `${order.total}` and `${order.customer.name}`
  read keys of a map, `${lines.0}` an index of a list, and a member of an
  object whose class is reflected (`@tomReflector`). A step that is not there
  is a missing value. A value that is no map, no list and not reflected cannot
  be read into, which is an error.
- **A value may be computed:** a function without arguments
  (`params: {'count': () => items.length}`) is called when the text reads
  the parameter, and only then; its result is the value, read into by a path
  like any other. A member that is such a function is called the same way. A
  text that never uses the parameter never calls it.
- **An observable is read as the value it holds**, wherever a value is read:
  inserted (`${name}` with a `TomString` shows `Ada`), in a condition
  (`TomBool(false)` does not hold), compared, passed to a function, repeated
  over (`%{for}` walks a `TomList` and reads each item), and on a path
  (`${totals.eu}` into a `TomMap`). An observable holding null is a missing
  value. A `TomClass` has no single value: a path reads its members
  (`${order.total}`, `${order.address.city}`), and each member is read as its
  value. A function's result is read the same way. The value is read when the
  text is rendered, and a Tom widget renders its texts when it is
  constructed, so it shows a change when it is constructed again.
  `tom_flutter_ui`'s `TomObsText` (one text) and `TomObserving` (the Tom
  widgets its builder constructs) do that themselves: they follow every
  observable in their widgets' `params` — at the top level and inside plain
  maps and lists, a `TomClass`, `TomList` or `TomMap` as a whole — and show a
  change at once. A function value is not followed, since what it reads is
  not known; such a widget names those observables in its `observe:` list
  (`tom_flutter_ui/doc/observing.md`).
- **A caller decides how a value is shown** with `valueToText`: a package
  family whose parameters can be text references of its own resolves them
  there.

## Context values

`#{name}` reads the `TomResourceContext`: named values that hold for the whole
application or for one server request, not for one call.

```dart
TomResourceContext.setLocale('de', 'CH');            // language and country
TomResourceContext.setTimeZone('Europe/Zurich');     // the reader's zone
TomResourceContext.setApplication({'stage': 'prod'}); // once per application

// On a server, per request; concurrent requests keep their own values.
TomResourceContext.run({'language': 'fr', 'tenant': 'acme'}, () => handle());
```

- `language` and `country` are context values like any other. The language is
  `en` until one is set, and it decides the plural form of a count. Language
  and country together are the locale numbers and dates are formatted for.
- `timeZone` is the reader's time zone (`Europe/Berlin`): the date and time
  functions show every date and time in it, and in UTC while none is set
  ([The reader's zone](#the-readers-zone)).
- A value set with `run` wins over the application's value of the same name; a
  nested `run` wins over the one around it.
- A context value that is not set stays as written, like a parameter.
- Changing the application's context is announced like a new text bundle
  (`TomTextResourceProvider.appResourcesRevision`), so texts that read it are
  shown again.

## Imports

`@{key}` is replaced by the text at `key`, rendered with the same parameters.

| Form | Reads |
| ---- | ----- |
| `@{common.save}` | the text at `common.save` |
| `@{.signature}` | a sibling: the text beside this one (`mail.body` → `mail.signature`) |
| `@{..footer}` | one level further up (`mail.parts.body` → `mail.footer`); each further dot one more |
| `@{salutation.${gender}}` | a key built from a parameter or a context value |
| `@{salutation.${gender}, salutation.other}` | alternatives: the first that exists |

- **A missing import shows its key**, as a missing text does everywhere.
- **An alternative built from a missing value does not exist**, and the next
  one is tried. When none could even be named, the marker stays as written.
- **An import that leads back to itself is an error** naming the chain
  (`a.x -> a.y -> a.x`).
- **A relative import needs a key.** A text rendered without one
  (`fillTextParams`) cannot import relative to itself.
- **`@{key@tom_default}`** reads the text from the named hierarchy
  `tom_default` ([Structure of the resources](#structure-of-the-resources)).
  The imports of that text stay in it: its `@{.x}` is a sibling in
  `tom_default`. A render reads named hierarchies through its
  `hierarchyLookup`; a `TomResourceTree` loads every hierarchy its texts
  name and answers them (`(key, stem) => tree.textAt(key, stem: stem)`).

## Counts and choices

A text that depends on a count, or on a choice such as a form of address, is
**one entry per form**, and the text picks the entry.

A count has one entry per plural form of the language, named as CLDR names
them: `zero`, `one`, `two`, `few`, `many`, `other`. English has `one` and
`other`; Polish adds `few` and `many`; Arabic uses all six. `other` is the form
every language has.

```json
"resultsMessage": {
  "zero": "No results",
  "one": "1 result",
  "other": "${count} results"
}
```

```dart
texts.count('resultsMessage', n); // zero for 0 when there is one, else the form of n, else other
```

Inside a text, the `plural` function names the form, and an import takes it:

```text
@{.resultsMessage.${count|plural}}
@{.resultsMessage.${count|plural:zero}, .resultsMessage.${count|plural}}
```

`plural:zero` answers `zero` for 0 (a language may word "none" although its
rules have no such form), and the plural form otherwise.

A choice works the same way with a parameter instead of a function:

```json
"salutation": { "female": "Mrs", "male": "Mr", "other": "" },
"greeting": "Dear @{.salutation.${gender}, .salutation.other} ${lastName}"
```

`TomPluralRules` holds the rules: `categoryOf(count, language)` and
`formsOf(language)`, the forms a count text of that language needs. It covers
ar, cs, da, de, el, en, es, fi, fr, he, hu, id, it, ja, ko, nb, nl, no, pl, pt,
ru, sk, sv, th, tr, uk, vi and zh; any other language takes the rule of English.

## Functions

A function is called as a filter, `${value|name:argument}`, or directly,
`${name(argument, …)}`. As a filter it receives the value on its left first.
Filters apply left to right: `${name|trim|upper}`.

An argument is a quoted text (`'…'`), a number, `true` / `false` / `null`, or a
marker (`${other}`, `#{stage}`, `@{key}`). After a filter's `:` an argument may
also be written bare, up to the next `:` or `|`: `${text|cut:40}`.

A filter is skipped for a missing value, which stays missing. `default`,
`count`, `option`, `personName` and the predicates are called for it.

| Function | Result |
| -------- | ------ |
| `upper`, `lower`, `capitalize`, `trim` | the text in upper case, in lower case, with its first letter in upper case, without surrounding space |
| `cut:n`, `cut:n:'…'` | at most n characters, cut at the last space before the limit; the second argument is appended when something was cut |
| `cutBytes:n`, `cutBytes:n:encoding` | as many whole characters as fit into n bytes of UTF-8 (the default), ISO 8859-1 (`cutBytes:n:'iso-8859-1'`) or ASCII (`cutBytes:n:ascii`) |
| `default:x` | `x` when the value is missing or empty, else the value |
| `prefix:x`, `suffix:x` | `x` before or after the value, only when the value is not empty: `${street}${city\|prefix:', '}` |
| `replace:a:b` | every `a` replaced by `b` |
| `xml`, `html` | `&`, `<`, `>`, `"` and `'` escaped |
| `json` | escaped for a JSON string, without the quotes |
| `url` | percent-encoded as a URL component |
| `stripMarkup` | without `<…>` tags |
| `join`, `join:separator` | the items of a list joined (by a comma and a space), empty items left out |
| `first`, `rest` | the first item of a list; the list without its first item |
| `count` | the number of items of a list, entries of a map or characters of a text |
| `matches(value, pattern)` | whether the whole value matches the regular expression |
| `contains(value, x)`, `startsWith(value, x)`, `endsWith(value, x)` | as named; `contains` also asks a list for an item |
| `isEmpty(value)` | whether the value is missing, blank or an empty list |
| `all(a, b, …)`, `any(a, b, …)`, `none(a, b, …)` | whether all, at least one or none of the values are not empty |
| `notLatin(value)` | whether the value holds a character outside the Latin script |
| `t(key)`, `t(key, fallback)` | the text at a computed key, rendered with the same parameters; its key, or the fallback, when there is none |
| `exists(key)` | whether a text exists at the key |
| `config(key)`, `config(key, fallback)` | a value of the application configuration (`TomConfigResourceProvider`) |
| `option(value, key)` | the label of a chosen option: the text at `<key>.<value>`, else the value itself |
| `personName(first, last)` | the two names in the order of the text at `format.personName` (`${last} ${first}`), else first name, last name |
| `plural`, `plural:zero` | the plural form of a count in the current language |
| `number`, `currency`, `percent`, `date`, `time`, `dateTime`, `zone`, `zoneName`, `now` | numbers, dates and time zones: [the next section](#numbers-dates-and-time-zones) |

An application adds functions of its own; a text may call only what is
registered:

```dart
TomTextFunctions.register(
  'dealerLine',
  (args, context) => '${context.text(args[0])} (${context.context['dealerId']})',
);
// In a text: ${name|dealerLine}
```

The function receives its arguments and a `TomTextFunctionContext`: the key of
the text, the parameters, the context values, the language, the country and
the `locale` they make (`de_CH`), `text(value)` to
show a value as the text does, and `textAt(key)` to read another text.
`register(…, handlesMissing: true)` has it called for a missing value too.
Registering a name again replaces its function; `unregister(name)` removes it,
`isRegistered(name)` and `names` answer what is there.

`buildkit :tom-resources` refuses a text that calls a function neither Tom Core
nor the application registers. The application names its own functions in its
`buildkit.yaml`:

```yaml
tom-resources:
  functions: [dealerLine]
```

## Numbers, dates and time zones

These functions format for the locale the text is rendered for: the context's
`language` and `country` (`de_CH`), or the language and country a render names
(`TomTextTemplate.render(language: …, country: …)`; a server renders for the
reader's locale). A text rendered in another language than the context's is
formatted for that language alone: a Japanese text is not formatted the Swiss
way because the application runs in Switzerland. The locale data is
`package:intl`'s; a locale it does not know is formatted as its language, and a
language it does not know as English.

| Function | Result | `en` | `de` |
| -------- | ------ | ---- | ---- |
| `number` | the locale's decimal format | `1,234,567.891` | `1.234.567,891` |
| `number:'#,##0.00'` | a pattern: the digits from it, the symbols from the locale | `1,234,567.89` | `1.234.567,89` |
| `number:compact`, `number:compactLong` | the short forms | `1.23M`, `1.23 million` | `1,23 Mio.`, `1,23 Millionen` |
| `currency:EUR` | an amount with the currency's symbol and decimals | `€1,234.50` | `1.234,50 €` |
| `currency:EUR:code` | with the ISO code instead of the symbol | `EUR 1,234.50` | `1.234,50 EUR` |
| `currency` | in the locale's own currency | `$1,234.50` | `1.234,50 €` |
| `percent`, `percent:1` | a fraction as a percentage (0.256), with at most that many fraction digits | `26%`, `25.6%` | `26 %`, `25,6 %` |
| `date:short`, `date:medium`, `date:long`, `date:full` | a date; `medium` without a style | `3/9/2026`, `Mar 9, 2026`, `March 9, 2026`, `Monday, March 9, 2026` | `9.3.2026`, `9. März 2026`, `9. März 2026`, `Montag, 9. März 2026` |
| `time:short`, `time:medium` | a time; `short` without a style | `2:05 PM`, `2:05:07 PM` | `14:05`, `14:05:07` |
| `time:long`, `time:full` | with the zone's short or full name (`zoneName`) | `2:05:07 PM UTC` | `14:05:07 UTC` |
| `dateTime:short` … `dateTime:full` | date and time of one style; `medium` without a style | `3/9/2026 2:05 PM` | `9.3.2026 14:05` |
| `date:'yyyy-MM-dd'` (also `time`, `dateTime`) | an `intl` date pattern; it has no time-zone fields, `zoneName` shows the zone | `2026-03-09` | `2026-03-09` |
| `zone:'Europe/Berlin'` | the same instant in that zone; the functions after it show that zone's time | | |
| `zone:reader`, `zone:own` | in the reader's zone; in a zoned value's own zone | | |
| `zone:reader:${day}` | a `TomZonedTime` taken on `day`, a date in the time's own zone | | |
| `zoneName`, `zoneName:short` | the zone's abbreviation in force at the instant | `CET`, `CEST` | |
| `zoneName:full` | the text at `format.zoneName.<IANA id>` (`format.zoneName.Europe/Berlin`), else the IANA id | `Europe/Berlin` | `Mitteleuropäische Zeit` (from the resources) |
| `zoneName:narrow` | the offset from UTC | `UTC+1`, `UTC+5:30`, `UTC` | |
| `now`, `now('Asia/Tokyo')` | the current time (`TomTextFunctions.clock`) in the reader's zone, or in the zone named | | |

The numbers accept a `num`, a text holding one (`'1234.5'`) and an observable
of either (`TomInt`). The dates accept:

- a `DateTime`, by the instant it holds;
- a `TomZonedDateTime`, by its instant, and a `TomZonedDate`, by its midnight
  in its own zone: at one moment the date differs between Europe and
  Australia;
- a `TomZonedTime`, a wall time without a date, taken on today's date in its
  own zone, or on the date `zone` names;
- the observables of these (`TomDateTime`, `TomOZonedDate`, …), by their
  value.

Each is shown in the reader's zone, unless `zone` placed it in another first.

Any other value is an error naming the text's key and the function
(`function_failed`): a date that arrives as a text is converted by the code,
not guessed by the text.

A date's format often belongs to a country or a family of applications more
than to one text. A text can take its pattern from another key, which is looked
up through the reader's locale chain and the stems like every text. One key
then serves all the dates of a family, and a country can override it
(`app_de_AT`) without touching a sentence:

```yaml
formats:
  date: "dd.MM.yyyy"            # in a family's standard stem; app_de_AT may say "d. MMMM yyyy"
mail:
  due: "Due on ${due|date:@{formats.date}}."    # or ${due|date:${t('formats.date')}}
```

The names of months and weekdays (`MMM`, `MMMM`, `EEE`) come from the
formatting locale, so the pattern carries only their order. A bare word after
the `:` is a literal pattern, so the key must be written as an import or a
marker as above, never `date:t(...)`.

### The reader's zone

Every date and time is shown in the reader's zone, the context value
`timeZone`, and in UTC while none is set. A text names another zone only when
it means one:

```text
Your appointment: ${start|dateTime:long}                 # in your zone
The office opens at ${opening|zone:own|time} local time. # in the office's
Doors open ${doors|zone:reader:${day}|time}.             # a wall time on a day
```

- `zone:own` shows a zoned value in the zone it was given; a plain `DateTime`
  has none, and `zone:own` on it is an error.
- `zone:reader` names the reader's zone, where a text converts explicitly.
- A `TomZonedTime` needs a date to be converted, since the offset between two
  zones changes with summer time. Without one it is taken on today's date in
  its own zone; `zone:<zone>:<date>` names the date (a `DateTime`, a
  `TomZonedDate` or `2026-07-01`), read in the time's own zone.

The reader's zone is set by code, never by a text or the configuration:

```dart
// A client: the device's zone at start, beside its text install ...
await tomSetReaderTimeZone();
// ... and the user's choice from the settings.
TomResourceContext.setTimeZone('Asia/Tokyo');   // null: back to UTC

// A server, per request or per recipient.
TomResourceContext.run({'timeZone': user.timeZone}, () => sendReminder());
```

`tomSetReaderTimeZone` (`tom_core_kernel_base`) sets up the time-zone database
and sets the zone `tomDeviceTimeZone` finds: the one whose wall clock Dart's
local time reads, so a time a text formats and a local `DateTime` agree. In a
browser it takes the zone the browser names when its offsets agree with the
local time in every week of the coming year; on a desktop or a phone, where
the package reads no system file, the first zone of the database whose
offsets agree in every one of those weeks, so a time formats as in the zone
the system names.

`setTimeZone` refuses a zone the database does not know, and announces the
change like `setLocale`, so the texts are shown again. The announcement bumps
`TomTextResourceProvider.appResourcesRevision`, which `tom_flutter_ui`'s
`TomObsText` and `TomObserving` follow: their dates are shown in the new zone
at once, without a rebuild from above. A zone in the context
that the database does not know is an error when a date is shown.

The time-zone database is the kernel's (`TomTimezone`); on the web it must be
loaded at startup (`await tomSetupTimezones()`) before `zone` or `now` with a
zone is used. `tool/check_web_compile.sh` compiles the kernel with dart2js and
dart2wasm, so these functions are known to build for the browser.

## Conditions

```text
Call us%{if ${phone}} on ${phone}%{endif}.
%{if ${gender} == 'female'}Mrs%{elseif ${gender} == 'male'}Mr%{else}Mx%{endif}
```

A condition is written in the first subset of the expression language:

| Form | Holds when |
| ---- | ---------- |
| `${name}`, `#{name}`, `@{key}` | the value is set: not missing, not `false`, not blank, not an empty list. `0` is set. |
| `!…` | the condition after it does not hold |
| `a == b`, `a != b` | the two values, as texts, are equal or not |
| `function(…)` | the function answers true: `matches(${zip}, '^[0-9]{5}$')` |
| `a && b`, `a \|\| b`, `( … )` | both hold, one holds, grouping |

`%{elseif …}` and `%{else}` are optional, and conditions nest.

## Repetitions

```text
%{for line in ${lines}}- ${line.title}%{if !${lineLast}}, %{endif}%{endfor}
```

The part between `%{for item in ${list}}` and `%{endfor}` is rendered once per
item, with the item as `${item}` and three more values named after it:
`${itemIndex}` (from 0), `${itemFirst}` and `${itemLast}`. A missing or empty
list renders nothing; a value that is no list is an error.

## Reserved markers

- **`={ … }`** is reserved for the full expression language (comparisons of
  numbers, arithmetic, nested calls). A text that holds it is refused today.
  The conditions above are already written in that language, so they will not
  change.
- **`!{ … }`** hands its body to the `TomTextScriptEvaluator` the application
  installs (`TomTextTemplate.scriptEvaluator`), for example one over an
  interpreter. Tom Core has no script language of its own. Without an
  evaluator a text that holds the marker is an error.

An evaluator answers a value for the script; the value is shown as a parameter
of that value would be. It reads the text's key, the parameters, the context
values and the language from a `TomTextScriptScope`:

```dart
class UpperEvaluator implements TomTextScriptEvaluator {
  @override
  Object? evaluate(String script, TomTextScriptScope scope) =>
      '${scope.params[script.trim()] ?? ''}'.toUpperCase();
}

TomTextTemplate.scriptEvaluator = UpperEvaluator();
// "Hello !{ name }" with name = 'ada'  ->  "Hello ADA"
```

`buildkit :tom-resources` refuses a text that holds `!{ … }` unless the
application declares that it installs an evaluator (`script-evaluator: true`
in its `tom-resources:` section).

## Raw texts

A value that begins with `@raw:` is a raw text: every reader delivers the text
after the prefix, its placeholders not resolved, nothing else done to it.

```json
"formatHelp": "@raw:Write ${name} where the name goes."
```

```dart
texts.text('formatHelp');  // Write ${name} where the name goes.
```

- It holds per value, so a translation that should stay raw writes the prefix
  too; `buildkit :tom-resources` warns when the reference text and a
  translation disagree.
- An import or `t(key)` of a raw text delivers it the same way.
- A raw text is never parsed, so it may hold anything, a marker that would not
  parse included, and no policy applies to it.
- `TomTextResourceProvider.getText` answers the text as written, prefix
  included; the readers ([Where a text is rendered](#where-a-text-is-rendered))
  remove it.
- A text that really begins with `@raw:` is written `@@raw:…` in a resource
  file (as every text beginning with `@` is written `@@`); it is delivered as
  that text, unrendered.

## Text a user typed, and any string

The engine also renders text that is not a resource: a mail template a user
typed, a string the code builds. It runs there under a **policy** that says
what the text may use, and no resource is read.

| Policy | For | Allowed | Not allowed |
| ------ | --- | ------- | ----------- |
| `TomTextPolicy.userText` | text a user typed | parameters by plain name (`${name}`), the text, escaping, list, predicate, name, count, number, date and time-zone functions, `%{if}` over those, doubled-prefix literals | imports `@{…}`, context values `#{…}`, member paths `${a.b}`, the lookup functions `t`, `exists`, `config`, `option`, the application's own functions, scripts `!{ }`, repetitions `%{for}` |
| `TomTextPolicy.standalone` | any string, without the resource system | everything else: context values, member paths, repetitions, the application's functions | imports `@{…}`, the lookup functions, scripts `!{ }` |

Under both, a function must be registered, and `={ }` never parses.

**Rendering:** `TomTextTemplate.renderRestricted` renders a string under a
policy (`userText` by default) with no lookup; a marker the policy does not
allow throws a `TomTextTemplateException` (`forbidden_marker`) naming it, and
nothing is rendered. `contextValues` are laid over the current resource
context: the values `#{name}` reads under `standalone`, and the `language` /
`country` the formatting functions use.

```dart
TomTextTemplate.renderRestricted(
  userTemplate,
  params: {'name': customer.name, 'due': invoice.dueDate},
  contextValues: {'language': customer.language},
);
```

`render` and `renderText` take a `policy:` too.

**Cleaning:** `TomTextTemplate.sanitize(text)` answers the text with every
marker the policy does not allow escaped, so it shows as typed instead of
being read, and the findings (`kind`, `detail`, `position`) of what it
escaped, for telling the user:

```dart
final cleaned = TomTextTemplate.sanitize(r'Hi ${name}, @{secret}');
cleaned.text;      // Hi ${name}, @@{secret}  -> renders "Hi Ada, @{secret}"
cleaned.findings;  // [import at 12: the import @{secret}]
```

- A marker holding a forbidden one is escaped whole, its inner markers
  included.
- A forbidden `%{if}` (a condition over a forbidden value) or `%{for}` has all
  of its block's markers escaped, so the blocks stay balanced; the parts
  inside are checked on their own.
- A text that does not parse is escaped as a whole (finding `malformed`).
- A raw text is left as it is.

A cleaned text always renders under the policy it was cleaned for.
`TomTextTemplate.escape(text)` escapes every marker: the text then renders as
exactly itself. `template.findings(policy)` lists what a policy does not allow
without changing anything.

## Errors

A text that cannot be rendered throws a `TomTextTemplateException`. It is never
shown with its raw markers. The exception names the resource key of the text
(`textKey`), the offset of the faulty marker (`position`) and what went wrong
(`kind`, the last segment of its key `resources.text_template.<kind>`):

| Kind | Cause |
| ---- | ----- |
| `malformed_marker` | a marker that is not closed, has no name, or holds something unexpected |
| `unknown_directive` | a `%{…}` that is none of `if`, `elseif`, `else`, `endif`, `for`, `endfor` |
| `unbalanced_block` | an `if` or `for` that is not closed, or closed without being open |
| `unknown_function` | a function that is not registered |
| `function_failed` | a function that threw, for example on a wrong argument |
| `import_cycle` | an import that leads back to itself |
| `relative_import_without_key` | `@{.x}` in a text rendered without a key |
| `hierarchy_unavailable` | `@{key@hierarchy}` in a text rendered without a `hierarchyLookup` |
| `unreadable_member` | `${a.b}` where `a` is no map, no list and not reflected |
| `not_a_list` | `%{for}` over a value that is no list |
| `expression_reserved` | `={ … }` |
| `script_evaluator_missing` | `!{ … }` without an installed evaluator |
| `forbidden_marker` | a marker the policy of the render does not allow ([Text a user typed, and any string](#text-a-user-typed-and-any-string)) |

Three things are not errors, because they show where they can be seen: a
parameter without a value (the marker stays), a missing import (its key), a
missing text (its key).

`TomTextTemplate.parse(text)` also answers what a text uses, for a checker:
`parameterNames`, `contextNames`, `functionNames`, `hierarchyNames` and
`usesScripts`; `buildkit :tom-resources` checks an application's assembled
files with them.

## Structure of the resources

The markers above work inside one text when it is shown. The **structure** of
the resources is resolved earlier, once, when a tree is built: which files are
read, in which order, and the values that begin with `@`. The resolver is
`TomResourceHierarchy` (`tom_resource_hierarchy.dart`).

### Sources, stems and hierarchies

- **A source** (`TomResourceSource`) answers the tree of a stem in a locale
  and the content of a file, asynchronously. `TomMemoryResourceSource` holds
  files in memory; an application writes a source for a database or a remote
  server; `TomResourceSource.chain([database, files])` asks in order and
  takes the first answer.
- **A stem** is the base name of a family of files. `forge_app` is read as
  `forge_app.json` (the reference), `forge_app_de.json`,
  `forge_app_de_CH.json`, the last winning. A file may be JSON or YAML
  (`.json`, `.yaml`, `.yml`).
- **A hierarchy** is an ordered list of stems, a later one winning:
  `TomResourceHierarchy(['tom_default', 'forge_shared', 'forge_app'],
  source: …)`.
- **Context stems** follow the plain stems when the context hierarchy is set
  (`TomResourceContext.setHierarchy(['region', 'city'])`) and has values.
  With `region` = `EU` and `city` = `Hamburg` the order is: every plain stem;
  then `<stem>@EU` for every stem; then `<stem>@EU@Hamburg` for every stem;
  each with its locale chain (`forge_app@EU_de.json`). A name without a value
  ends the chain. The names accumulate, so the Hamburg in the US
  (`forge_app@US@Hamburg`) stays apart.
- **Merging:** maps merge key by key; a text, a number or a list replaces
  what is below it, as does a map laid on a text; `"@remove"` deletes the
  key from the stems below (a later stem may set it again).
- **A named hierarchy** is a stem addressed by `@stem` in a reference or an
  import (`@ref:buttons@tom_default`, `@{mail.hello@tom_default}`). It is
  loaded with the same locale chain and kept.

### The locale chain

Every stem is read in the locale chain of the language and country, the
reference first and the most specific last, a later file winning:

| Language, country | Files of the stem `forge_app` |
| ----------------- | ----------------------------- |
| `de`, none | `forge_app`, `forge_app_de` |
| `de`, `CH` | `forge_app`, `forge_app_de`, `forge_app_de_CH` |

A file source looks for each name as `.json`, `.yaml` and `.yml`; a file that
does not exist is left out. A key that a language's file does not hold keeps
the reference file's wording. A context stem has its own
chain (`forge_app@EU`, `forge_app@EU_de`, `forge_app@EU_de_CH`). The chain
belongs to the stem: `forge_shared_de` is below `forge_app` when `forge_app`
comes later. A hierarchy built with `localized: false` reads one file per stem
and no chain: configuration and authorization files.

`hierarchy.load()` builds the tree for `TomResourceContext.current`: its
language, country and context path. A tree is kept per locale and context
path, so a server serving many dealers keeps one per context, and each
request (`TomResourceContext.run`) picks its own.

### Values that begin with `@`

| Value | Meaning |
| ----- | ------- |
| `"@ref:buttons.ok"` | The value at that key: a text or a whole subtree. Resolved after all merging, so a later stem that changes the target shows through. `@ref:.sibling` and `@ref:..up.one` are relative to the key that holds it; `@ref:key@tom_default` reads the named hierarchy. Alternatives are tried in order, the first that exists taken: `@ref:a.x, a.y`. |
| `"@ref:.salutation.${gender}, .salutation.other"` | A **deferred reference**: its path holds `${…}` or `#{…}`, so it is resolved at each read, not when the tree is built ([Deferred references](#deferred-references)). |
| `"@file:mails/welcome.tpl"` | The file's content as a text, relative to the file that names it. It is a text like any other, so it may hold `${…}` markers. |
| `"@tree:shared/address.yaml"` | The file read as a tree (JSON or YAML) and placed here. It may hold `@` values itself, relative to its own file. |
| `"...": "@ref:shared.buttons"` | Spread: the entries of that map are added to this one, and the keys this map already has win. A list is applied in order: `"...": ["@ref:a", "@tree:b.yaml", "@ref:c@tom_default"]`. The `...` key itself does not remain. A relative `@ref:.x` in it is a key of this map. |
| `"@remove"` | Deletes the key from the stems below. It acts while the stems are merged; a `...` spread is resolved afterwards and may add the key again, so a key kept out of a spread gets a value of its own. |
| `"@raw:…"` | A raw text: kept as it is, delivered without the prefix and unrendered ([Raw texts](#raw-texts)). |
| `"@@…"` | A text that really begins with `@`; one `@` is removed (`"@@remove"` is the text `@remove`; `"@@raw:…"` and `"@@ref:…"` are delivered as the texts `@raw:…` and `@ref:…`). |
| key `"<name>@<path>@<stem>"` | A **key directive**: takes the subtree at `path` of the hierarchy `stem` (`.` the tree being built) in by the mode its value names ([Key directives](#key-directives)). The key itself does not remain. |

Any other value that begins with `@` and a name and a colon (`@rfe:x`) is an
error; other values that begin with `@` (`@D@…`, an e-mail address) are text.

A named hierarchy also serves as a profile that other trees take parts of:

| To take from the profile `stem` | Write |
| ------------------------------- | ----- |
| the entries of the subtree at `path`, the map's own keys winning | `"...": "@ref:path@stem"`, or the key `"x@path@stem": "..."` |
| one entry `keyName` of it | `"keyName": "@ref:path.keyName@stem"`, or `"keyName@path@stem": "@"` |
| the whole subtree | `"keyName": "@ref:path@stem"`, or `"keyName@path@stem": "="` |
| anything with a mode or options: the source winning, a deep merge, a subset, renaming, an optional source | a [key directive](#key-directives) |

`@ref:` is the spelling for one value (`"title": "@ref:.heading"`), and a
`...` list spreads several sources in order; the key directive is for
operations.

A tree is built whole or not at all. Every directive is resolved into a new
tree; when one fails, the load throws a `TomResourceStructureException` and
nothing is kept: the next load reads the sources again, and the trees built
before stay as they were. Its `kind` is one of:

| Kind | Cause |
| ---- | ----- |
| `missing_target` | an `@ref:` whose key does not exist |
| `missing_file` | an `@file:` or `@tree:` whose file does not exist |
| `cycle` | a reference that leads back to itself, a file that includes itself, a tree that holds itself |
| `not_a_map` | a `...` entry, or a key directive whose mode needs a map, that names no map |
| `unreadable_file` | an `@tree:` file that is no JSON or YAML map |
| `malformed_directive` | an unknown `@name:`, a `...` entry that is no `@ref:` or `@tree:`, a relative reference that leaves the tree; a key directive with an unknown mode or field or a marker in its key, a key with more than two `@` that is no directive; a deferred reference that does not parse or names its hierarchy with a marker, a `...` entry with a marker |

#### Key directives

A key of the form `"<name>@<path>@<stem>"`, three non-empty parts, takes a
subtree in. `<path>` is a dotted path, absolute or relative to the map that
holds the directive (`.x`, `..x`); `<stem>` names the hierarchy it is read
from, a single `.` the tree being built. The key is literal: a marker in it
is refused. It is resolved when the tree is built, after all stems are merged
and the `...` spreads applied, so a later stem can change or `@remove` the
directive, and a later stem that changes the source shows through. A key with
one `@`, or two around an empty part (`support@example.com`,
`@D@2026-01-01`), is an ordinary key.

The value names the mode:

| Value | Mode | Writes |
| ----- | ---- | ------ |
| `"..."` | spread, local wins | the subtree's entries into the holding map; a key the map has stays |
| `"...!"` | spread, source wins | the same; the subtree's entry replaces the map's |
| `"@"` | take one | `<name>` = the subtree's entry `<name>` (a missing entry is `missing_target`) |
| `"="` | take all | `<name>` = the whole subtree, a copy |
| `"<<"` | merge, local wins | `<name>` = the subtree merged deeply under the existing `<name>` |
| `"<<!"` | merge, source wins | the same, the subtree's values winning |
| `"..<<"` | deep spread, local wins | the subtree merged deeply into the holding map |

In a spread and a merge `<name>` only tells two directives of one map apart;
it is not written. Or the value is a map, every field optional but `mode`:

```yaml
"buttons@common.dialog.buttons@tom_default":
  mode: spread          # spread | take | takeAll | merge | deepSpread
  wins: local           # local | source  (spread, merge and deepSpread only)
  only: [ok, cancel]    # keep only these keys of the subtree
  except: [help]        # drop these keys of the subtree
  rename: {ok: confirm} # write a key of the subtree under another name
  lists: replace        # replace | append | merge: how a list meets a list
  optional: true        # a missing source is no error: nothing is written
  remove: [legacyHint]  # delete these keys of the holding map afterwards
```

`lists: append` puts the source's items after this tree's, `merge` only those
it does not hold yet. An unknown mode or field is an error naming the key: a
misspelt option never silently does nothing. The short forms are the long
form with `mode` and `wins` set. Directives apply in texts, configuration and
authorization files alike; `@tree:` files are placed with `@tree:` or a `...`
entry, not by a directive.

#### Deferred references

A `@ref:` whose path holds `${…}` or `#{…}` chooses its target when it is
read:

```json
"salutation": { "female": "Dear Mrs ${name}", "other": "Dear ${name}" },
"greeting":   "@ref:.salutation.${gender}, .salutation.other",
"footer":     "@ref:mail.footers.#{tenant}, mail.footers.default"
```

- **When the tree is built** it stays as written. What is checked then: it
  parses, its hierarchies are literal (`@ref:x@#{profile}` is refused), and
  its alternatives without markers exist (`missing_target` otherwise). A
  literal reference that copies one makes its relative paths absolute, so it
  keeps pointing where it was written.
- **At a read** its keys are built from the read's parameters and the
  current context, by the rules of an [import](#imports): an alternative a
  missing value is built from does not exist, and the first that exists
  answers. A text is rendered with the same parameters
  (`TomTexts.text`, `TomCtr`, the server's localized texts, an import of
  it); a subtree is answered as a subtree and a configuration value as it is
  (`getObject`, `TomDeferredReference`).
- **None existing** answers as a missing key: the key for `getText` and
  `text`, null for `textOrNull` and an object read.
- **A cycle** at a read throws, naming the chain.
- **Configuration and authorization** reads have no parameters, so only
  `#{…}` chooses a target there: a configuration value, a catalogue
  `default`, a policy's grade (in the file, or in a named hierarchy loaded
  with it). `${…}` in a `TomYaml` file stays its environment substitution.
- **Not deferred:** a `...` spread or a key directive with a marker is
  refused, since which keys a map has is settled when the tree is built.
- A text rendered with a policy (`renderRestricted`) never reads a reference:
  `@ref:…` typed by a user is shown as typed.
- `buildkit :tom-resources` ships it as written, checks its literal
  alternatives, and warns about a reference whose last alternative is built
  from markers (`deferred_without_fallback`).

The exception names the chain of references or files followed (`chain`), the
source, the file and the key that hold the directive.

### Where the trees come from

The sources that ship are `TomMemoryResourceSource`, `TomFileResourceSource`
(a directory, from `package:tom_core_kernel/tom_core_kernel_io.dart`) and, in
`tom_core_flutter`, `TomAssetResourceSource` (a Flutter `AssetBundle`). The
application's providers read a hierarchy
(`TomTextResourceProvider.fromHierarchy`,
`TomConfigResourceProvider.fromHierarchy`) and follow a change of its context;
the authorization file is read with `TomCatalogueAuthorization.loadHierarchy`.
How they are set up: [resources.md](resources.md#stems-hierarchies-and-sources).

### Assembled at build time

An application built with `buildkit :tom-resources` ships one file per
language, assembled from the resource files of the packages it uses: each
package's file is a stem placed under the scope the application mounts it at,
and the application's overrides are the last stem. The command resolves every
`@ref:`, `@file:`, `@tree:`, `...` and `@remove` with the same resolver, so the
shipped files hold none, and a directive that cannot be resolved fails the
build naming the language and the file. Context stems and named hierarchies
are not assembled; they come from a source at run time, so an application
whose texts import from a named hierarchy (`@{key@tom_default}`) builds its
provider over a hierarchy that holds it. After assembling, the command checks the texts:
that they parse, the functions they call, `!{ … }` without a declared
evaluator, parameters a translation uses that the reference text does not, and
the keys of the Tom widgets the code builds. The command is described in
`tom_build_kit`'s user guide.

## Writing texts in Dart source

In a resource file (JSON, YAML) a text is written as it is. In Dart source,
`${` inside an ordinary string is Dart's own interpolation, so a text there is
a **raw string**, or escapes the dollar:

```dart
const fallback = r'Renamed ${from} to ${to}.';
const sameText = 'Renamed \${from} to \${to}.';
```
