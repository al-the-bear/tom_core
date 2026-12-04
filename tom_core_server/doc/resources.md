# Resources Module

Resource text chosen by the **recipient's** locale rather than the process's.
The kernel's `TomTextResourceProvider` is a singleton with one installed bundle
— exactly right for a client, where there is one user looking at one screen, and
exactly wrong for a server, which renders text for many users in many languages
concurrently. This module makes the locale an argument.

## Table of Contents

- [Overview](#overview)
- [Why the Kernel Provider Is Not Enough](#why-the-kernel-provider-is-not-enough)
- [Naming a Locale](#naming-a-locale)
  - [Two ways to read a principal's locale](#two-ways-to-read-a-principals-locale)
- [The Fallback Chain](#the-fallback-chain)
  - [Asking the other question](#asking-the-other-question)
- [A Miss Is Null, Never the Key](#a-miss-is-null-never-the-key)
- [Parameters](#parameters)
- [The Reader's Time Zone](#the-readers-time-zone)
- [Installing a Bundle Set](#installing-a-bundle-set)
  - [The bean is what a service reads when it is not handed one](#the-bean-is-what-a-service-reads-when-it-is-not-handed-one)
  - [The keys are validated, not just normalised](#the-keys-are-validated-not-just-normalised)
- [Core Components](#core-components)
- [Not Yet Implemented](#not-yet-implemented)
- [Verification](#verification)
- [Dependencies](#dependencies)

---

## Overview

| Type | Kind | Purpose |
| ---- | ---- | ------- |
| `TomTextLocale` | class | A language, optionally narrowed by a country |
| `TomLocalizedTextResources` | class | One `TomTextResourceProvider` per locale, plus the rule for picking one |
| `TomResourceLocaleException` | class | Raised when a locale cannot be formed from what a caller supplied |

## Why the Kernel Provider Is Not Enough

`TomTextResourceProvider` holds **one** bundle, swapped when the user's language
changes. There is no moment at which a server could meaningfully "switch to
German": it is answering a German user and an English one in the same event
loop. So the locale has to travel with the lookup.

That is the *only* thing this module adds. Everything about how a key resolves
— the dot-notation tree walk, the flat-key fallback, what counts as a String —
stays in `TomTextResourceProvider`; `TomLocalizedTextResources` holds a provider
per locale and decides which one answers. Reimplementing the walk would give a
deployment two resolution semantics for one bundle format, and the first key
that resolved on the client but not in an email would be a genuinely hard bug to
see.

## Naming a Locale

`TomTextLocale` is deliberately not Dart's `Locale` — that lives in `dart:ui`
and would drag Flutter into a server package — and not a bare `String`, which
would leave every call site to decide whether `de-AT`, `de_AT` and `DE_at` name
the same bundle. They do:

```dart
TomTextLocale('DE', 'at').tag;         // 'de_AT'
TomTextLocale.parse('de-at').tag;      // 'de_AT'
TomTextLocale.parse('de').tag;         // 'de'
TomTextLocale.parse('zh-Hans-CN').tag; // 'zh_CN'
```

Both separators are accepted because both are in the wild: POSIX and Java write
`_`, BCP 47 and HTTP write `-`. A bundle keyed one way that a user record spells
the other way is a silent miss, not an error, which is why normalisation is the
constructor's job rather than each caller's.

The last line is the same argument one step further. A BCP 47 tag does not put
the region in a fixed position: for the languages that have more than one script,
the script comes first, so China is the *third* subtag of `zh-Hans-CN`. The
region is therefore found by shape — the first subtag that could be an ISO 3166-1
alpha-2 code — with scripts, extlangs and variants skipped and a singleton
(`en-US-x-private`) ending the search. Reading the second subtag positionally
gave `zh_HANS`, a key naming no locale, and because the chain still reached bare
`zh` the deployment saw Chinese text and never learnt that its `zh_CN` bundle was
unreachable.

That shape is enforced rather than assumed. A country that is not an assigned
ISO 3166-1 alpha-2 code raises `TomResourceLocaleException` with
`resources.locale.invalid_country` instead of becoming an unmatchable bundle
key:

```dart
TomTextLocale('de', 'AUT');            // throws
TomTextLocale.lenient('de', 'AUT').tag; // 'de'
```

Use `TomTextLocale.lenient` for a value this process does not control. A
principal's country and a 2FA context's arrive from a client request, and a
client sending `AUT` should cost the country, not the delivery — so those paths
drop an unusable country rather than refuse it. A bundle for the bare language
exists; the refused key never did.

Shape is necessary and not sufficient, though, and the insufficiency is the
common case rather than an edge one. ISO 3166-1 permanently withholds `AA`,
`QM`–`QZ`, `XA`–`XZ` and `ZZ` from assignment so that applications can use them
privately, and applications do: this stack writes `XX` for "no country", CLDR
writes `ZZ`. They are two letters, so a shape check admits precisely the class
of value guaranteed never to name a bundle.

```dart
TomTextLocale('en', 'XX');              // throws — XX is not a country
TomTextLocale.lenient('en', 'XX').tag;  // 'en'
```

`XX` is not a value somebody has to go out of their way to produce.
`TomAuthenticationMessage.clientCountry` **defaults** to it, so any client whose device
names no region sends it verbatim and it lands on `TomPrincipal.clientCountry`
through an ordinary sign-in. Before the range was refused, `fromPrincipal` built
`en_XX` from exactly that principal — a key nothing carries, resolved through
bare `en`, reported nowhere. The text came out right and the deployment could
not learn that its regional bundles were unreachable.

The kernel's `TomContextProviders.getCountry` answers the same sentinel, which
is where the other half of this belongs — see [Two Ways to Read a Principal's
Locale](#two-ways-to-read-a-principals-locale).

For a user, `TomTextLocale.fromPrincipal` reads the locale off the principal
(leniently, for exactly that reason):

```dart
final locale = TomTextLocale.fromPrincipal(principal); // may be null
```

The **stored** language (`TomPrincipal.language` / `.country`) wins over the
client device's (`.clientLanguage` / `.clientCountry`). A mail is read later,
often elsewhere, so the user's recorded preference is the durable answer; the
device locale is a fact about one sign-in and serves only when there is no
preference to honour. A principal that names neither yields `null` rather than a
guess, so the deployment's default locale is applied in one place instead of
each caller inventing `'en'`.

### Two Ways to Read a Principal's Locale

`fromPrincipal` is not the only thing that reads those fields. The kernel's
`TomContextProviders` exposes all four as context entries —
`getLanguage`, `getCountry`, `getClientLanguage`, `getClientCountry`. The two
are not rivals, because they answer different questions:

| | `TomContextProviders` | `TomTextLocale.fromPrincipal` |
| --- | --- | --- |
| Reads | one named field | the stored pair, else the device pair |
| When absent | a sentinel (`'en'`, `'XX'`) | `null` |
| Answers | *what the principal says* | *what to render in* |

The kernel's accessors deliberately do not choose between the pairs: a caller
that needs one specific claim — an audit entry recording what the device said, a
diagnostic naming what the user chose — must be able to ask for that one and not
be handed a blend. **`fromPrincipal` is authoritative for rendering text for a
recipient**, and it is the only one of the two that makes the precedence
decision.

What makes this worth stating is that the accessors *compose*, and composing
them looks like the obvious route to a locale:

```dart
TomTextLocale(TomContextProviders.getLanguage(), TomContextProviders.getCountry());
```

For a principal that names no locale, that reads `'en'` and `'XX'` — and `en_XX`
is a bundle key nothing carries. Because the country invariant refuses the
user-assigned range, this now throws rather than falling through to `en` in
silence. Reach for `fromPrincipal` instead, and let the `null` fall through to
the deployment's default.

## The Fallback Chain

A lookup walks, in order:

1. the requested locale's exact tag (`de_AT`),
2. its bare language (`de`),
3. the default locale's tag, then its bare language.

Per **key**, not per bundle. A half-translated `de` bundle therefore serves the
strings it has and falls through to the default locale for the rest, which is
what a translation in progress actually looks like. The alternative — a bundle
being all-or-nothing — means the first untranslated key silently reverts a whole
message to another language.

```dart
texts.textOrNull('email.password_reset.subject', locale: TomTextLocale('de', 'AT'));
// de_AT if it has the key, else de, else the default locale
```

*Which* locale the chain ends at belongs to the deployment. `defaultLocale` is a
required constructor argument with no framework-supplied value, so a set built
with `TomTextLocale('fr')` falls through to French. There is no privileged
language, and that is deliberate: a built-in English would be precisely the
ambient assumption this module exists to remove.

`resolveLocale` reports which bundle a lookup *would* read from, so a caller that
must state the language it rendered — a `Content-Language` header, a stored copy
of a sent mail — can say so truthfully rather than echoing what was asked for.

**The framework is one such caller.** `TomEmailService.render` puts a
`Content-Language` header on every message from exactly this, so a request for
`fr` against a set that carries none is labelled `en` — what the recipient
actually receives. The tag is written the way a header spells it (`de-AT`, not
`de_AT`), and a `Content-Language` the caller supplied wins, because a
deployment assembling one message from several bundles knows something the
resolver cannot.

It answers `null` when the chain reaches no bundle, which is not the same as the
set being empty. Every chain ends with the default locale's own tags, so `null`
says precisely that the set carries no bundle for its **default** locale — a set
holding only `fr` with a default of `en` answers `null` for `de` while carrying a
perfectly usable `fr`. That distinction matters because the usual
`resolveLocale(requested) ?? defaultLocale` reads as dead code to anyone who took
`null` for "empty", when it is the branch that fires on exactly that wiring fault
— and names a language nothing was rendered in.

### Asking the other question

`exists` follows the chain, which is right for "will this render". A
**completeness check** wants the opposite: whether somebody actually wrote the
German. `exists` answers `true` for every key the default locale carries, so a
test built on it passes on a `de` bundle that is entirely empty — precisely the
gap such a test exists to find. `isTranslated(key, locale)` is un-chained and
answers that question:

```dart
texts.exists('email.password_reset.text', locale: austrian);      // true — via the default (en)
texts.isTranslated('email.password_reset.text', austrian);        // false
```

`advanced_ops_server`'s `ops_digest_test.dart` uses it to turn a translation gap
into a red suite rather than a blank line in somebody's mail.

## A Miss Is Null, Never the Key

`TomTextResourceProvider.getText` answers an unknown key with the key itself. On
a screen that is the right failure: the button reads
`two_factor.totp.enrol.submit`, which is unmistakable and gets fixed. In an
email it is not — nobody sees the subject line before the recipient does.

So this module offers only `textOrNull`, and the caller decides how loudly to
fail. `TomEmailService` fails at send, before anything is queued.

## Parameters

Texts are written in the kernel's text language (`TomTextTemplate`, reference:
`tom_core_kernel/doc/resources/text_language.md`), the same the client's texts
use, so one bundle serves both tiers and a translator sees one syntax rather
than two. A parameter is `${name}`:

```yaml
email:
  password_reset:
    subject: "Reset your password, ${firstname}"
```

```dart
texts.textOrNull(
  'email.password_reset.subject',
  locale: locale,
  parameters: {'firstname': principal.user.firstname},
);
```

A parameter with no value is left as written rather than blanked or reported.
Braces without a prefix are plain text, so a body may hold inline CSS as it is;
and a *visible* `${firstname}` in a proof-read mail is caught by the person
proof-reading it, which an empty gap is not.

The rest of the language works here as on a client, for the locale asked for:
`@{other.key}` imports another text through the same fallback chain,
`%{if ${name}}…%{endif}` shows a part only when a parameter is set, and the
`plural` function names the plural form of a count in the locale's language
(`@{.overdue.${count|plural}}`). A text that is not well formed throws a
`TomTextTemplateException` naming its key.

Numbers and dates are formatted for the reader (`${amount|currency:EUR}`,
`${due|zone:'Europe/Berlin'|date:long}`): in the language of the text the
chain found, and with the reader's country when that text is in the reader's
language. A `de_CH` reader served from the `de` bundle sees `CHF 1'234.50`; an
Italian reader served the English fallback sees English amounts, matching the
words around them.

A parameter whose value is `null` counts as absent, so it lands in exactly that
case. `parameters` is `Map<String, Object?>` and the example above shows why:
`TomUser.firstname` is nullable, so a caller writing the obvious thing hands over
a null without meaning anything by it. Interpolating it would produce `Reset your
password, null` — text that reads as finished and so slips past the proof-reader
the rule above depends on. Leaving `${firstname}` standing puts the missing value
where somebody will see it.

`TomLocalizedTextResources.substitute` is exposed as a static so a caller holding
text from elsewhere — a database column, a message already resolved — substitutes
it the same way rather than writing a second `replaceAll` loop.

## The Reader's Time Zone

The kernel's date and time functions show every date and time in the reader's
zone, the resource context's `timeZone`, and in UTC without one. On a server
the reader is chosen per render, like the locale:

- **A request** renders in the signed-in user's zone:
  `tomDefaultAuthenticationMiddleware` runs the handler in a resource context
  carrying `TomPrincipal.timezone` (when the time-zone database knows it). An
  anonymous request renders in UTC.
- **A message to someone else** names its recipient's zone:
  `textOrNull(..., timeZone: 'Asia/Tokyo')`, the `timeZone` of
  `TomEmailRequest`, `TomSmsRequest` and `TomPushRequest` (their `toPrincipal`
  forms take the principal's), and a notification recipient's
  (`TomNotificationRecipient.timeZone`, kept with a digest).

```dart
texts.textOrNull(
  'mail.reminder.text',
  locale: TomTextLocale.fromPrincipal(user),
  parameters: {'start': appointment.start},
  timeZone: user.timezone,
);
```

A text that wants another zone says so: `${start|zone:own|time}` for a zoned
value's own zone (the kernel's text-language reference, *The reader's zone*).

## Installing a Bundle Set

```dart
final texts = TomLocalizedTextResources(
  defaultLocale: TomTextLocale('en'),
  bundles: {
    'en': TomYaml.loadTextBundle('resources/text_en.yaml'),
    'de': TomYaml.loadTextBundle('resources/text_de.yaml'),
  },
);

TomBean.withType<TomLocalizedTextResources>(texts);
```

`TomYaml.loadTextBundle` comes from the configuration module and reads the
file as written. Not `loadYamlFile`: that one expands `${VAR:default}`
placeholders from the environment, and a text's `${…}` are the text language's
parameters, so it would answer `${user}` with the process's `USER` and turn
`${due|date:'yyyy-MM-dd'}` into `'yyyy-MM-dd'`. `loadTextBundle` throws
`PathNotFoundException` when the file is absent,
which is the right failure for a bundle the deployment declared. For a message
naming the path, check `existsSync` first — `advanced_ops_server`'s
`ops_texts.dart` does, because a bundle missing from a container image is
otherwise reported as a bare filesystem error at startup.

`TomLocalizedTextResources.ofProviders` takes providers that are already
constructed, for a deployment whose bundles come from somewhere with its own
loading rules — a database, an asset archive, `TomTextResourceProvider.load`.

`TomLocalizedTextResources.resolve()` answers the installed bean, or `null`. It
is nullable with **no** fallback: an empty default would render every message
blank, and a blank message that was *sent* is worse than a wiring error that was
raised.

### The bean is what a service reads when it is not handed one

`TomTemplatedMessageService` — and so `TomEmailService` and `TomSmsService` —
takes `texts` as an **optional** argument. Leave it out and the service resolves
the installed bean per render; pass one and that set wins, which is how a test
uses a fixture bundle and how a second service renders from a different set.
With neither, the first render throws
`messaging.<channel>.texts.not_configured` rather than rendering blank.

```dart
TomBean.withType<TomLocalizedTextResources>(texts);   // once, at bootstrap

final email = TomEmailService(outbox: outbox);        // reads the bean
final fixture = TomEmailService(outbox: outbox, texts: testBundles); // overrides it
```

Resolved per render rather than at construction, so a bootstrap may build its
services before it reads its bundles off disk — an order that is otherwise
wrong for no reason the caller could see.

**This is the wiring, not a convenience.** A deployment with nowhere to put the
set writes a static field of its own, which is a process-wide singleton with
none of a bean's substitutability: nothing else can reach it and no test can
replace it without editing the file that declares it.
`advanced_ops_server` did exactly that until it had this — `OpsTexts.install()`
is now the one line, and its digest service is constructed with no `texts`
argument at all.

### The Keys Are Validated, Not Just Normalised

Constructing a bundle set parses every key, so the map is not merely data: a key
that names **no language** raises `TomResourceLocaleException` at construction.

```dart
TomLocalizedTextResources(
  defaultLocale: TomTextLocale('en'),
  bundles: {'': {'greeting': 'Hello'}},  // throws resources.locale.empty_language
);
```

That is an empty key, a blank one, or one whose first subtag is empty (`_AT`).
Everything else parses — `parse` finds the region by shape and drops what cannot
be one, so `es-419` and `en_XX` become `es` and `en` rather than being refused.
A missing language is the one thing it cannot recover from. The check lives in
`ofProviders`, which the factory delegates to, so both constructors carry it.

Worth expecting because of where keys come from. Deriving them from file names
(`text_de-AT.yaml` → `de-AT`) is the documented pattern, so a stray `text_.yaml`
or a mis-globbed directory entry is a **bootstrap failure** — and the message
names a locale rather than the file that produced it. Where the path is worth
reporting, check it at the loader; `advanced_ops_server`'s `ops_texts.dart` does
exactly that for a missing file.

The other consequence of normalising into a map is quieter: two keys can name
one locale, and the last of them wins with nothing said.

```dart
final bundles = {'en': {...}, 'en_XX': {...}};  // one bundle; the second wins
```

Usually that is the intent — `de-AT` and `de_AT` *should* be one bundle. It
stops being the intent when the second key is one the deployment believed was a
separate regional variant: `en_XX` looks like a country and is not one, so
`locales` reports a single `en` and the set is indistinguishable from one
written that way on purpose.

## Core Components

| Component | File | Responsibility |
| --------- | ---- | -------------- |
| `TomTextLocale` | `localized_text_resources.dart` | Normalised language/country pair; parsing, the fallback tags, derivation from a principal |
| `TomLocalizedTextResources` | `localized_text_resources.dart` | Bundle-per-locale storage, chain resolution, parameter substitution, bean lookup |
| `TomResourceLocaleException` | `localized_text_resources.dart` | A locale that cannot be formed; not client-visible. Raised by `TomTextLocale`'s constructor — and so by the bundle-set constructors, which parse their keys |

## Not Yet Implemented

- **A bundle set is fixed at construction.** `_bundles` is filled by the
  constructor and never changed: there is no add, replace or reload. Correcting
  a translation or adding a language means building a new
  `TomLocalizedTextResources` and re-registering the bean, which in practice
  means restarting the process.
  <!-- unpinned: absence — no add, replace or reload exists -->
- **Numbers and dates are not formatted for the locale.** A value is inserted
  as its `toString()`: a `DateTime` and a `double` come out in the same shape
  for every locale, so the caller formats them before passing them. (Plural
  forms and choices are there: one key per form, chosen by `plural` or by a
  parameter.)
  <!-- pinned: test/documented_limitations_test.dart › substitution interpolates through toString, the same everywhere -->
- **An unfilled parameter is left in the text and reported to nobody.** A
  parameter that is missing, or whose value is `null`, leaves `${name}` standing
  where a reader will see it. That is deliberate — writing the word `null` reads
  as finished prose and slips past a proof-reader, where a bare marker does
  not — but nothing tells the *program* it happened, so there is no way to fail
  a send on it.
  <!-- pinned: test/resources_test.dart › a null parameter leaves the placeholder rather than writing null -->
- **Two keys naming one locale collapse silently.** Tags are normalised before
  they are stored, so `{'en': …, 'en_XX': …}` yields a single `en` bundle and
  the last one wins with no warning. Usually that is the point — `de-AT` and
  `de_AT` *should* be one bundle — and it stops being the point when the second
  key is one the deployment believed was a separate regional variant.
  <!-- pinned: test/resources_test.dart › two keys naming one locale collapse, and the last one wins -->
- **There is no completeness report.** `isTranslated(key, locale)` answers for
  one key at a time; nothing lists the keys a locale is missing, so "is the
  German bundle finished" is a question a deployment answers with its own script
  over `locales` and its own key inventory.
  <!-- unpinned: absence — no completeness report exists -->

## Verification

`test/resources_test.dart` covers the module: naming a locale — case folding,
both separator conventions, the region found by shape rather than by position,
the countries that are refused (the malformed ones, and the user-assigned codes
that are well-formed but can never name one) and the boundary variant that drops
one instead — and resolving through a bundle set, where the per-key fall-through, the
configured default, the `null` for a miss, parameter substitution and the
`exists`/`isTranslated`/`resolveLocale` distinctions are each pinned.

The bundle keys are pinned on both sides: the language-less ones that throw
(through each constructor separately, since a deployment loading from a database
reaches only `ofProviders`), the ones that merely normalise, and the pair that
collapses onto a single tag.

`TomResourceLocaleException` is pinned as itself and not as a member of the
exception family. That distinction is the whole of the type: it carries no field
and no behaviour, so an assertion naming the base `TomServerException` would hold
just as well for anything else the constructor might raise, and the one property
justifying the type's existence — that it is never client-visible — would go
unasserted. The suite pins that property, the two keys apart from each other, the
refused country carried as a parameter, and that a caller catching the base type
still reaches it.

```bash
dart run example/resources/resources_example.dart
```

`example/resources/resources_example.dart` walks the same ground in ten steps,
all in memory: bundles are maps, so nothing there opens a file or a connection.
Its bundles are built so that each rung of the chain is reachable on its own —
`de` is half translated and `de_AT` thinner still — because the properties a
reader most needs to have seen happen rather than read about are the ones the
chain makes: a country variant answering before its language, a key the variant
does not carry landing on **that language** rather than on the default, a
half-translated bundle serving what it has and falling through for the rest, and
a placeholder with no value left standing where a proof-reader can see it.

Its ninth step is `resolveLocale`: which bundle actually answered, which is the
question a caller has to settle before it can *state* the language it rendered.
`TomEmailService` settles it the same way for the `Content-Language` header it
puts on every message it renders, so the header names the bundle that answered
rather than the locale that was asked for — a request for `fr` against a set
that carries none is labelled `en`, because that is what a recipient receives.

It closes on the completeness check a deployment runs in CI — `isTranslated`
asked key by key over the default locale's own bundle, naming what a target
locale has not translated. The step asserts beside it that `exists` answers true
for every one of those keys, which is why `exists` cannot be that check: the
chain always reaches the default locale, so it reports that a render will find
*something*, not that anybody wrote a translation.

Every step checks its own result through the package's throwing `check` helper,
and `test/examples_test.dart` runs it.

It renders against `test/fixtures/localized_texts.dart`, a deliberately
half-translated set that `test/email_service_test.dart` shares. That
incompleteness is the point of the fixture: against a fully translated set, an
implementation ignoring the locale altogether passes every assertion.

`advanced_ops_server`'s `ops_digest_test.dart` shows the other use — turning a
translation gap into a red suite rather than a blank line in somebody's mail.

## Dependencies

| Dependency | Kind | Imported by | For |
| ---------- | ---- | ----------- | --- |
| `tom_core_kernel` | package | every file | `TomTextResourceProvider` (the resolution this module layers over), `TomPrincipal`, `TomBean` |
| [little_things](little_things.md) | module | every file | `TomServerException`, the base of `TomResourceLocaleException` |

Not a dependency of the module, but of anyone installing one: the
**configuration** module supplies `TomYaml.loadTextBundle`, which is how a
bundle gets from a YAML file into the `bundles` map (see `doc/configuration.md`).
This module takes maps and does not read files, so the loader is the caller's
choice; `loadTextBundle` substitutes nothing, because a text's `${…}` are its
parameters. A deployment-specific value — a support address, a base URL —
reaches a text as a context value (`#{supportAddress}`) or through the `config`
function of the text language.

Consumers: the messaging module's `TomEmailService` (see `doc/messaging.md`).
Any server-side text rendered *for a user* rather than *for the process* belongs
here.
