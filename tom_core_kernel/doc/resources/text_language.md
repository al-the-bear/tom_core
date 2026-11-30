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
- [Conditions](#conditions)
- [Repetitions](#repetitions)
- [Reserved markers](#reserved-markers)
- [Errors](#errors)
- [Writing texts in Dart source](#writing-texts-in-dart-source)

---

## At a glance

A marker is **a prefix character followed by `{`**. Braces without a prefix are
ordinary text, so `{` and `}` never need escaping. A prefix written twice is the
literal: `$${` shows `${`.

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
`toString()`.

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
- **A caller decides how a value is shown** with `valueToText`: a package
  family whose parameters can be text references of its own resolves them
  there.

## Context values

`#{name}` reads the `TomResourceContext`: named values that hold for the whole
application or for one server request, not for one call.

```dart
TomResourceContext.setLocale('de', 'CH');            // language and country
TomResourceContext.setApplication({'stage': 'prod'}); // once per application

// On a server, per request; concurrent requests keep their own values.
TomResourceContext.run({'language': 'fr', 'tenant': 'acme'}, () => handle());
```

- `language` and `country` are context values like any other. The language is
  `en` until one is set, and it decides the plural form of a count.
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
- **`@{key@hierarchy}`** names another hierarchy of resource files. It is
  parsed, and it is an error until hierarchies are available.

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
| `join`, `join:separator` | the items of a list joined (by `, `), empty items left out |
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
the text, the parameters, the context values, the language, `text(value)` to
show a value as the text does, and `textAt(key)` to read another text.
`register(…, handlesMissing: true)` has it called for a missing value too.
Registering a name again replaces its function.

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
| `hierarchy_unavailable` | `@{key@hierarchy}` |
| `unreadable_member` | `${a.b}` where `a` is no map, no list and not reflected |
| `not_a_list` | `%{for}` over a value that is no list |
| `expression_reserved` | `={ … }` |
| `script_evaluator_missing` | `!{ … }` without an installed evaluator |

Three things are not errors, because they show where they can be seen: a
parameter without a value (the marker stays), a missing import (its key), a
missing text (its key).

`TomTextTemplate.parse(text)` also answers what a text uses, for a checker:
`parameterNames`, `contextNames` and `functionNames`.

## Writing texts in Dart source

In a resource file (JSON, YAML) a text is written as it is. In Dart source,
`${` inside an ordinary string is Dart's own interpolation, so a text there is
a **raw string**, or escapes the dollar:

```dart
const fallback = r'Renamed ${from} to ${to}.';
const sameText = 'Renamed \${from} to \${to}.';
```
