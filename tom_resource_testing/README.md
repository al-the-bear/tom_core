# tom_resource_testing

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and published on pub.dev.

> **⚠️ Work in progress — unstable API.** The Tom Core packages are under active
> development and not yet stable. Their version numbers carry no promise about
> API maturity: they are publishing counters, not semver. The patch number is
> bumped on every change — **including breaking changes** — so a patch bump may
> break you. Expect the public surface to shift without notice. Not recommended
> for production use yet.

Test support for a Tom package's resource files: its texts loaded and installed
as Tom Core's text resources under the scope an application mounts it under,
its authorization grades installed for a test, and the coverage checks that hold
the text files, the authorization file and the code to each other.

## Overview

A Tom package keeps its user-visible texts in
`lib/resources/<package-name>_<language>.json` and names them in code by ids
relative to the package (`rename.nameField`); the scope a component is
constructed in supplies the front of the path. The rules are the workspace
guideline `_agent_guidelines/i18n.md`. This package is what a package's tests
use to follow them:

- **`PackageTexts`** loads the file, mounts its block under a scope (the
  package name, or any scope path an application uses, `a.b` nesting it one
  level deeper), installs it as the `TomTextResourceProvider` and runs a body
  in that scope, so a component is constructed exactly as an application
  mounts it. `withPackageTexts` does all of it and clears the texts
  afterwards; `clearTexts` belongs in `tearDown`.
- **`expectTextCoverage`** runs the coverage check and fails the test naming
  every finding with its file, line, id and key; `checkTextCoverage` answers
  the report instead.
- **`expectAuthCoverage`** does the same for the package's authorization file,
  `lib/resources/<package-name>_auth.json` (the workspace guideline
  `_agent_guidelines/ui_authorization.md`); `checkAuthCoverage` answers the
  report.
- **`withAuthGrades`** runs a body with fixed grades installed as Tom Core's
  authorization and puts the previous adapter back; **`PackageAuth`** reads
  the package's authorization file as Tom Core's `TomCatalogueAuthorization`,
  mounted under the package name, with or without a policy.

Pure Dart on `tom_core_kernel` only: Flutter and pure-Dart packages take it as
a dev dependency alike. It takes no test framework (a failed check throws,
which fails a test in `package:test` and `flutter_test` alike) and no analyzer
(the sources are read lexically, which is enough because ids are written as
literals by rule).

## Adding it to a package

`pubspec.yaml`:

```yaml
dev_dependencies:
  tom_resource_testing:
    path: ../../core/tom_resource_testing # relative to the package; not on pub.dev
```

`test/i18n_coverage_test.dart`, one test:

```dart
import 'package:test/test.dart'; // flutter_test in a Flutter package
import 'package:tom_resource_testing/tom_resource_testing.dart';

void main() {
  test('texts and code agree', () => expectTextCoverage('my_package'));
}
```

A widget test of a component:

```dart
late PackageTexts texts;
setUp(() => texts = PackageTexts.load('my_package')..install());
tearDown(clearTexts);

testWidgets('the dialog', (tester) async {
  await tester.pumpWidget(
    MaterialApp(home: texts.run(() => RenameDialog(onRename: (_) {}))),
  );
  expect(find.text('Rename file'), findsOneWidget);
});
```

and the same component mounted elsewhere, as the guideline asks once per
component: `texts.installAt(['files', 'workbench.explorer'])`, then
`runInScopePath('workbench.explorer', () => RenameDialog(...))`.

`test/auth_coverage_test.dart`, one test:

```dart
void main() {
  test('authorization and code agree', () => expectAuthCoverage('my_package'));
}
```

A widget test of the grades a component shows (paths under the package name,
the scope a test constructs in; a key may be a pattern, `prefix.*` or `*`):

```dart
testWidgets('a viewer sees Rename disabled', (tester) async {
  await withAuthGrades({
    'my_package.rename.renameButton': TomAuthState.disabled,
  }, () async {
    await tester.pumpWidget(MaterialApp(home: texts.run(() => RenameDialog(...))));
    // ...
  });
});
```

or under a policy, from the package's own file:

```dart
TomAuthorization.adapter = PackageAuth.load('my_package').adapterFor(
  ['viewer'],
  policy: {'roles': {'viewer': {'fallback': 'default', 'tags': {'edit': 'read'}}}},
);
```

## The coverage check

`checkTextCoverage(packageName)` reads `lib/resources/` and every Dart file of
`lib/` under the package root and reports:

| Kind | What |
| --- | --- |
| `missingId`, `missingKey` | an id (or id and key) the code uses that the reference file (`_en`) lacks |
| `unusedEntry` | an element of the file no code uses |
| `noSuffix` | an entry with texts whose name ends in no type suffix (`nameText`, `saveButton`, ...) |
| `disallowedKey`, `missingRequiredKey` | a key the element's kind does not allow, or a required one it lacks (the keys its components read in tom_flutter_ui's text-key catalogue, plus the guideline's own: see below); for a form element, a key its class does not read |
| `placeholders` | the parameters a call passes and the parameters the text reads differ (Tom Core's text language: a loop's own variables, `%{for item in ${items}}` with `${item}` and `${itemLast}`, are none); a raw text is never compared |
| `literal`, `unusedAllowance` | a user-visible string literal left in `lib/`; an allow-list entry that matches nothing |
| `language` | another language's file lacks a text, has one the reference lacks, or differs in its placeholders (extra plural forms `zero`, `two`, `few` are allowed); or carries a setting, which is not translated |
| `shape` | the file breaks the guideline's shape: the top level is not the package name alone, a dotted key, `null`, a list |
| `nonLiteralId`, `packageName` | an id written with an interpolation, a form field whose form writes no literal `formId`, or an id naming the package |

**Raw texts** (`@raw:…`, shown exactly as written) hold no markers: their
`${name}` is no placeholder and their `@{…}` imports nothing. A call is never
compared with a raw text's parameters (whoever reads it gets it without the
prefix and may fill it in itself), a raw text has no placeholders when another
language's file is compared, and an element only a raw text names is an
`unusedEntry`. A text
starting `@@raw:` is a normal text.

**The keys of an element** come from its name's type suffix and
tom_flutter_ui's text-key catalogue. `TextElementKinds.standard` is the
guideline's suffix table (its section 3): per suffix the components that draw
such an element (`Field`: `TomTextField`, `TomTextFormField`,
`TomCupertinoTextField`), the keys no component reads (a field's
`error.<name>`, a captioned button's `tooltip`) and the guideline's required
keys. The check resolves it against the catalogue (`resolvedWith`): an entry
may hold every key one of the components reads (settings included), and must
hold, besides one of the guideline's alternatives, every key all of them
require (a drawer's `label`). A kind whose elements are also read with
`TomCtr` (`alsoReadWithoutComponent`: a message, sometimes a `TomSnackBar`'s
content) requires only the table's alternatives. The components are widget
wrappers (`wrappers` of the catalogue) or the components that read texts of
their own without being one (`components`: `TomEmptyState`, `TomAction`). A
kind no component draws (a view, an editor) keeps the keys the table gives it.
Every wrapper of the catalogue that reads a text is a component of a kind, or
one of the slot wrappers (`TextElementKinds.slotWrappers`: `TomExpanded`,
`TomFlexible`, ...) that pass their `child` slot to a `TomText` and draw no
element of their own; `test/element_kinds_test.dart` holds that, and holds the
kinds equal to the guideline's table.

**The catalogue** (`TextKeyCatalogue`) is tom_flutter_ui's
`lib/resources/tom_flutter_ui_text_keys.json`, read from the tom_flutter_ui
the checked package resolves (its `.dart_tool/package_config.json`), so it
always matches the widgets the package draws. A package that resolves no
tom_flutter_ui, or has not been resolved yet, gets the copy this package
ships (`TextKeyCatalogue.bundled`), which tom_flutter_ui's own test writes
and holds equal to the file. `catalogue:` passes another.

**Form elements** are found and checked by class. A form field takes its id
as its first argument under its form's `formId`
(`super(formId: 'customer')` and `TomFormStringInput('name', '', form: this)`
read `customer.name`): the check finds every constructor of a class the
catalogue lists under `formFields` and places the field under the `formId`
literal of the class that constructs it. A field built by a
`TomFormFieldFamily` method (`family.stringInput('email', '', form: this)`)
is found the same way, when the call passes `form:`, and read with both
classes the method can build (`formFieldFamily` of the catalogue). A list
form or list toolbar named by
`tomId` (`TomListFormToolbar(tomId: 'addressesList', ...)`) is a form element
too. A form element needs no type suffix; it may hold the keys its class reads
(all optional), the shared captions (`form.*`, `file.*`) and validation
messages (`error.*`). A key the catalogue marks `setting` (a field's
`validators`, a date input's `dateFormat`) is read and never shown, so only
the reference file carries it.

**Ids** are found where a `TextIdCarrier` says: `tomId: '<id>'` and
`TomCtr.resolvePath('<id>', ...)` always (`TextIdCarrier.standard`), plus the
carriers a package family adds for its own text reference type, e.g.
`TextIdCarrier.call(r'\bForgeText', includesKey: true, paramsArgument: 'params')`;
`implicitParams` names the parameters such a call passes beside its map
(`TomTexts.count` passes `count`:
`TextIdCarrier.call(r'\btexts\.count', paramsArgument: 'params', implicitParams: {'count'})`).
A `tomId` on a wrapper that reads no text (the catalogue lists no key for it:
`TomSegmentedButton`, `TomCheckbox`, `TomSwitch`, `TomDialog`) names an element
without texts of its own: it needs no entry, and is still declared for
authorization when it is interactive.

**User-visible literals** are told by a heuristic (two words with a space
between, or one capitalised word, letters of any script: `Save`, `Größe`,
`Français`); literals that are arguments of log,
trail, assertion, error and exception, key, `RegExp` and `Uri` calls
(`defaultNonUserCalls`, extended with `nonUserCalls`) are not reported, nor
`import` URIs. What is left and is still not translated goes into
`allowedLiterals`, each with its reason. `checkLiterals: false` skips the
literal check for a package not migrated yet.

## The authorization coverage check

`checkAuthCoverage(packageName)` reads `lib/resources/<package>_auth.json` and
every Dart file of `lib/`, finding ids by the same carriers (a carrier whose
literal includes a key names the element without it,
`actions.saveAction.label` → `actions.saveAction`), and reports:

| Kind | What |
| --- | --- |
| `undeclared` | an interactive element the code names that the file does not declare: a kind with `interactive` in `TextElementKinds.standard` (buttons, fields, selects, toggles, sliders, dialogs, tiles, chips, tabs, actions, views and panels, editors) |
| `unusedDeclaration` | a declared element (a name with a type suffix) no code names |
| `noSuffix` | a declared leaf whose name ends in no type suffix |
| `unknownGrade`, `unknownTag` | a `default` that is no grade, a tag outside `TomAuthTags.all` |
| `shape` | the top level is not the package name alone, a node that is no object, `tags` that is no list, a dotted name, `default` or `tags` on the package block; or no file while the code names interactive elements |
| `nonLiteralId`, `packageName` | an id written with an interpolation, or one naming the package |

Ids the code builds from data (a view's, an editor type's or a setting's id
turned into its element id) cannot be read from source: the package's test
passes them as `usedIds`, computed from its real registrations, and they count
as uses like the others.

Texts, tooltips, badges and messages need no declaration: they follow the
element they belong to. A package whose code names no interactive element
needs no file. The element names of the kinds table are the ones Tom Core's
`TomUiElementNames` knows, held equal by a test.

## Tests

`test/fixtures/rename_demo` is the guidelines' worked example, verbatim, and
passes both checks; `test/fixtures/broken_demo` and
`test/fixtures/broken_auth_demo` break every rule of the text check and of the
authorization check once; `no_auth_demo` and `plain_demo` are a package that
needs an authorization file and one that does not; `form_demo` holds form
fields, a list toolbar, a setting and a form without a literal `formId`.
`test/text_key_catalogue_test.dart` reads the catalogue from a resolved
tom_flutter_ui and falls back to the bundled copy.
`test/worked_example_test.dart` holds the fixture to the guideline.

---

Part of [Tom Core](../README.md).

<!-- markdownlint-disable-file MD013 MD028 -->
