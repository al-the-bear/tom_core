# Forms Module

`forms/` is the **declarative form system** of `tom_flutter_ui`: a data model
(`TomForm` / `TomField`) that binds to a reflected `TomClass`, a validation
layer, pluggable selectable sources, a typed event bus, a Material + Cupertino
style/decoration system, and the full field catalogue behind a
`TomFormFieldFamily` factory.

The guiding split is **data vs presentation**. A `TomForm` is a *model*: it owns
the fields, their dirty/valid state, the bind→edit→validate→save lifecycle, and
authorization — none of which needs a widget tree. Each `TomField` exposes a
`widget` getter that renders that state; swapping the Material concrete for its
Cupertino sibling changes the rendering without touching the model.

> **Looking for a signature?** This document explains what the module is for
> and how its parts fit together.
> [api/api_summary_forms.md](api/api_summary_forms.md) is the symbol-level
> mirror: one section per exported type — all 202 of them — and every public
> static.

## Table of Contents

- [Overview](#overview)
- [Data model: `TomForm` and `TomField`](#data-model-tomform-and-tomfield)
- [Validation](#validation)
- [Selectable sources](#selectable-sources)
- [The event bus](#the-event-bus)
- [Style and decoration](#style-and-decoration)
- [The field catalogue and `TomFormFieldFamily`](#the-field-catalogue-and-tomformfieldfamily)
- [Captions and wording](#captions-and-wording)
- [Text keys per field](#text-keys-per-field)
- [File fields](#file-fields)
- [List and master-detail forms](#list-and-master-detail-forms)
- [Dependencies](#dependencies)

---

## Overview

| Symbol | Kind | Purpose |
| --- | --- | --- |
| `TomForm<T extends TomClass>` | abstract class | Owns fields and the bind/save/discard/validate lifecycle; is a `TomScreenElementsProvider`, `TomActionController`, and `TomFormEventSource`. |
| `TomField<T>` | abstract class | A single value with dirty tracking (`get`/`set`/`commit`/`reset`), validation state, and 5-layer authorization; renders via its `widget` getter. |
| `TomValidators` | class | Built-in `required`/`email`/`minLength`/`maxLength`/`pattern`/`min`/`max`/`minItems`/`maxItems`/`compose` rules, each a static factory. |
| `TomValidationResult` | sealed class | `TomValidationPristine` / `TomValidationSuccess` / `TomValidationError` / `TomValidationPending`. |
| `TomFormValidationError` | class | A cross-field error spanning several `TomField`s. |
| `TomSelectableItem<T>` / `TomSelectableSource<T>` | class / abstract class | Items for selection fields; `TomStaticSelectableSource` is the fixed-list implementation. |
| `TomEnumSelectableSource<E extends Enum>` | class | Enum options whose labels come from the text bundle and re-emit on a locale change. |
| `TomFormEvent` (+ subtypes) | class | Field/form/list lifecycle events fired on the bus. |
| `TomFormEventListener` / `TomFormInspector` | mixin / class | Typed event handling; the inspector buffers and filters events. |
| `TomFormStyle` / `TomBreakpoint` / `TomLabelPlacement` … | classes / enum | The responsive, themeable decoration system and anatomy placement enums. |
| `TomFormFieldFamily` | class | Builds a Material or Cupertino concrete from one declaration, returning the shared abstract base. |
| `TomListForm` / `TomMasterDetailListForm` … | classes | Collections of sub-forms with add/remove/reorder. |

## Data model: `TomForm` and `TomField`

A concrete form extends `TomForm<T>` for its bound data type `T` and declares
its fields. `bind(T)` attaches a data object, edits flow through the fields,
`validate()` runs all field validators, and `save()` writes back (optionally
committing baselines so the fields are no longer dirty); `discard()` resets.
`isDirty` and `isValid` aggregate the field states.

**`isValid` means "validation has run and passed", not "the data is
acceptable".** A field starts at `TomValidationPristine`, and pristine is
deliberately not success — so a form freshly bound to entirely valid data
reports `isValid == false`. A field leaves pristine only when the user edits it
(`setValue`), when `validate()` forces it, or when it was declared
`autoValidate: true`. Editing one field clears that field alone, so a
multi-field form stays `isValid == false` until every field has been touched.
`commit()` returns fields to pristine, which means a successful `save()` also
returns `isValid` to `false`.

**So do not gate a Save button on `isValid`** — it would be disabled until the
user has touched every field, and disabled again the moment they save. Gate on
`isDirty` ("nothing to save") and let `save()` decide: it runs a full
`validate()` of its own before committing anything and returns `false` if the
data is bad, so it is safe to call on a form that has never been validated.

```dart
final onPressed = form.isDirty ? () async {
  if (!await form.save()) showErrors(form.fieldsWithErrors);
} : null;
```

Reach for `isValid` when you genuinely mean "has this form been checked and
passed" — reporting status after a validation pass, for instance.

`TomField<T>` is the unit of state and is fully usable without rendering:

```dart
final name = field; // some TomField<String>
name.get();             // current value
name.set('Bob');        // mutate; isDirty becomes true
name.isDirty;           // value != initialValue
name.commit();          // current value becomes the new initial (clears dirty)
name.reset();           // restore the initial value and clear validation state
await name.validate();  // run validators → TomValidationResult
```

Authorization is resolved by `TomField.resolveEffectiveAuth()` into a
`TomAuthState` (`none` < `disabled` < `read` < `full`), so a field can be
hidden, shown read-only, or made interactive without the form knowing why. Five
layers apply, in this order:

| # | Layer | Effect on the state so far |
| --- | --- | --- |
| 1 | The field's own resource, `TomAuthorization.resolveAuth(basePath)` | the starting state |
| 2 | Its `TomAuthorizationGroup`, via `applyMode` | narrows (`controlsWidest`, the default), replaces (`controlsAll`) or widens (`controlsNarrowest`) |
| 3 | The form's resource, under `<scopePath>.<formId>` | always narrows |
| 4 | A per-field `TomAuthorizer` | narrows (`authorizerNarrowsOnly`, the default) or decides outright (`authorizerDecides`) |
| 5 | A build-time `TomUIStateController` | can only narrow |

Only layers 3 and 5 are unconditionally restrictive; the group and the
authorizer can each widen, which is what makes "this whole group is editable
even though the individual fields are not" expressible. Every layer runs on
every resolution — skipping the group layer in particular is a severe bug,
because a group is the only thing that can restore a state an earlier layer
withheld.

Layers 1 and 2 resolve in the same frame. A field records the `TomScope` it was
built in as `constructionScope` — the form's scope, or the ambient one when it
has no form — and derives both `basePath` (`<frame>.<formId>.<tomId>`) and the
group path (`<frame>.<groupId>`) from it. They are a `<prefix>.<id>` pair, so a
prefix that differed between them would look up a ceiling belonging to some
other member. Capturing the frame rather than reading `TomScope.current` per
lookup is what makes the answer the same wherever it is read from: a field is a
long-lived object consulted from screens, from its group's inspection and from
tests alike.

The frame is one segment shallower than the field's own path on purpose. A form
is both a field container and a `TomActionController`, so a single group
routinely holds a field and an action of the same form; the `formId` is the
field's namespace within the frame, exactly as the controller id is the
action's in `TomAction.canonicalPath`, and both members therefore land on one
ceiling.

## Validation

`TomValidators` is a static factory of `TomValidator<T>` functions — each is a
`FutureOr<TomValidationResult> Function(T value)`, so rules can be sync or async.
`compose` chains rules and **stops on the first failure**:

```dart
final rule = TomValidators.compose<String>([
  TomValidators.required(),     // → error.required
  TomValidators.minLength(3),   // → error.minLength {min: 3}
  TomValidators.maxLength(12),  // → error.maxLength {max: 12}
]);
final result = await rule('ab'); // TomValidationError('error.minLength', {min: 3})
```

More precisely it returns the first result that is not `TomValidationSuccess`, and
an empty list is success. You do **not** need it for a field's `validators:`
list — a field runs that list in order and stops at the first error by itself.
Reach for `compose` where a *single* validator is required: nesting one rule set
inside another, or handing one function to `TomSlowValidator`. A composite is a
plain, fast validator however slow its members are; only `TomSlowValidator` grants
the long debounce and the `TomValidationPending` spinner.

`minItems` / `maxItems` bound the *size* of a collection rather than a value,
which is how a multi-select field expresses its selection count — the rules are
typed over `Iterable<Object?>` so they drop straight into a
`TomField<List<String>>` or `TomField<List<int>>`:

```dart
final toppings = TomFormStringFilterChips('toppings', const [], source: toppingsSource,
    validators: [TomValidators.minItems(2), TomValidators.maxItems(3)]);
```

Rules can also be named rather than constructed: `TomValidatorRegistry`
resolves a comma-separated declaration (`'required, minLength:8'`,
`'minItems:2, maxItems:3'`) read from the field's `<basePath>.validators`
resource, so a form's constraints are localisable and editable without a
rebuild. Applications register their own rules by name with `register`.

Results are a `sealed` family: `TomValidationPristine` (never validated),
`TomValidationSuccess`, `TomValidationError(errorKey, {params})`, and
`TomValidationPending` (async in flight). `TomValidationError` equality compares only
the `errorKey`, so tests can assert the key without reconstructing params.
`TomFormValidationError` represents a **cross-field** error (e.g. "end before
start"); it carries the involved `TomField`s and exposes their ids via `tomIds`.

### From key to sentence

A validator never carries a message, only a key. The built-ins emit these, with
the bound value in `params` where there is one:

| Rule | Error key | `params` |
| --- | --- | --- |
| `TomValidators.required()` | `error.required` | — |
| `TomValidators.minLength(n)` | `error.minLength` | `min` |
| `TomValidators.maxLength(n)` | `error.maxLength` | `max` |
| `TomValidators.email()` | `error.email` | — |
| `TomValidators.pattern(re)` | its `errorKey:` argument, default `error.format` | — |
| `TomValidators.min(n)` | `error.min` | `min` |
| `TomValidators.max(n)` | `error.max` | `max` |
| `TomValidators.minItems(n)` | `error.minItems` | `min` |
| `TomValidators.maxItems(n)` | `error.maxItems` | `max` |
| a file field's `allowedExtensions` | `error.fileExtension` | — |
| a file field's `maxSizeBytes` | `error.fileTooLarge` | — |

The two file rules are prepended by the file field itself, so a value set in
code is held to the same allow-list and size limit as one the picker returned;
`TomFileLabels` carries their default sentences.

The field resolves that key against `<basePath>.<key>` first — so
one field can override a message every other field shares — then the field's
scope, then the bare `<key>`, and finally **returns the key itself** as a
development indicator. Whatever level answers, the error's `params` are
substituted into it by `TomValidationError.interpolate`, so a template such as
`Use at least ${min} characters.` reaches the screen with the bound value in place
of the placeholder.

That last fallback is worth stating plainly, because it fails quietly: a key no
bundle defines does not throw, log, or render blank — it paints as
`error.invalidUrl`, which reads enough like a message to survive review and to
satisfy any test that merely asserts an error appeared. An application that
introduces its own `errorKey` should assert the resolved *sentence*, not the
presence of an error;
`core_flutter_acl_responsive/test/validation_message_test.dart` is the worked
example, and it also sweeps the rendered tree for any `Text` still starting with
`error.`.

## Selectable sources

Selection fields (dropdowns, pickers, lookups, search) read their options from a
`TomSelectableSource<T>`. Each option is a `TomSelectableItem<T>` (`value`, `label`,
optional `description`, and an `enabled` flag; equality is by `value`).
`TomStaticSelectableSource` wraps a fixed list and returns an **unmodifiable**
snapshot from `getItems()`; dynamic sources can additionally expose an
`itemsStream` (static sources return `null`).

`TomEnumSelectableSource<E extends Enum>` builds its options from `E.values` and
takes each label from the application text bundle under
`<scope>.<enumName>.<value>` — so enum options carry **no Dart-side label
table**. It observes `TomTextResourceProvider.appResourcesRevision` and re-emits
relabelled items on its `itemsStream`, which is what makes a locale switch
re-render an enum field without the caller rebuilding it. A value with no
resource key renders its raw enum name (and logs a warning) rather than nothing.
`TomFormFieldFamily.enumPickerFor` is the convenience constructor that builds the
source for you.

## The event bus

`TomForm` is a `TomFormEventSource` — `addListener` / `removeListener` /
`fireEvent`. Events are a typed hierarchy under `TomFormEvent` (carrying a
`timestamp`, a `source` id, and a `description`): field events
(`TomFieldValueChangedEvent`, `TomFieldValidatedEvent`, `TomFieldAuthChangedEvent`,
`TomFieldBoundEvent`, `TomFieldCommittedEvent`), form events (`TomFormBoundEvent`,
`TomFormSavedEvent`, `TomFormDiscardedEvent`, `TomFormValidatedEvent`), and list-form
events (`TomListItemAddedEvent`, `TomListItemRemovedEvent`, `TomListItemReorderedEvent`).

`TomFormEventListener` is a mixin with a no-op handler per event type and a
`handleEvent` dispatcher, so a listener overrides only what it cares about.
`TomFormInspector` is a ready-made collector — it buffers every event and offers
`ofType<E>()`, `fromSource(id)`, `length`, `isEmpty`, and `clear()` for
debugging, tests, or event-log UIs.

## Style and decoration

Form rendering is themeable and responsive, kept separate from the model:

- `TomFormStyle` / `TomFormStyleScope` deliver the active style down the tree;
  `TomThemeSpec` carries the theme spec, and the `cs.*` colour-scheme token
  resolvers (`resolveColorSchemeToken` / `resolveAnyColor` / `isColorSchemeToken`)
  map token strings to concrete `Color`s against the active `ColorScheme`.
- `TomBreakpoint` holds the shared `mobile` / `tablet` / `desktop` ladder
  (`600` / `1024` / `1200` by default) as **read-only getters**, retuned through
  the single `configure({mobile, tablet, desktop})` entry point — called once
  early at startup, and passing only the thresholds you want changed. There is
  no settable field, so a ladder cannot be reassigned from scattered call sites;
  `reset()` restores the defaults and exists so breakpoint state cannot leak
  between tests. `resolve(name)` maps a named key to its current pixel value
  (unknown names → `null`, i.e. "skip this entry"). It is the package's one
  breakpoint scale: the advanced container layout's form factors read
  `mobile` (where tablet starts) and `tablet` (where desktop starts).
- The anatomy enums (`TomLabelPlacement`, `TomErrorPlacement`, `TomRequiredIndicator`,
  `TomDescriptionPlacement`, `TomActionIconPlacement`) configure where each part of a
  field sits, consumed by the decoration mixins
  (`TomStringInputDecorationMixin`, `TomDropdownDecorationMixin`,
  `TomGenericFieldDecorationMixin`).

## The field catalogue and `TomFormFieldFamily`

Fields come in two families that share an abstract base
(`TomFormStringField`, `TomFormEnumField<T>`, `TomFormFileField`, …): the
Material `TomForm…` concretes and the Cupertino `TomCupertinoForm…` concretes.
`TomFormFieldFamily` is the factory that picks one at construction time while
returning the shared base, so a single declaration can resolve to either side —
e.g. swap families by breakpoint:

```dart
final family = isNarrow ? TomFormFieldFamily.cupertino : TomFormFieldFamily.material;
final name = family.stringInput('user.name', '');   // TomFormStringField
final age  = family.intInput('user.age', 0);        // TomFormIntField
final dob  = family.datePicker('user.dob', DateTime(2000),
    firstDate: DateTime(1900), lastDate: DateTime.now());
```

**A factory method exists exactly when a kind has a concrete on both sides.**
Twenty-seven methods cover strings (input, picker, segmented, multi-select),
numerics including currency, boolean switches and toggles, the date, time,
date-time, range and duration pickers, enum and object pickers, search and
lookup, and file upload and thumbnails — each with the nullable variants where
one exists.

Not every kind is two-sided, and the rule holds in the negative direction as
well: finding no method means the control genuinely exists on one side only,
not that the factory has a gap. Material alone offers the sliders, steppers,
radio groups, chips, the inline calendar, the date and time *text* inputs, the
percent input, the range sliders, the dropzone and the multi-checkbox;
Cupertino alone offers `TomCupertinoFormIntPicker` and
`TomCupertinoFormStringSearchInput`. Construct those directly.

Where the two concretes take different extras, the method exposes only what
both honour — `durationPicker` omits Material's `maxHours` and Cupertino's
`mode` / `minuteInterval`, because choosing either would be choosing a
rendering. Pass them by constructing the concrete.

`TomFormFieldFamily.material` / `.cupertino` are const singletons; `isCupertino`
reports which side a family resolves to.

### Tristate booleans

`TomFormBoolField` binds a `bool`, so it cannot express "not answered" —
that is a value-type limit, not a missing option. `TomFormNullableBoolField`
is the nullable sibling (`TomField<bool?>`, where `null` *is* the third
state), with `TomFormNullableBoolCheckbox` rendering an indeterminate
Material `Checkbox` and `TomCupertinoFormNullableBoolToggle` — Cupertino
having no such control — rendering a three-segment Off / — / On slider.
`family.nullableBoolToggle(…)` builds either. Its `tristate` flag (explicit
override → `<basePath>.tristate` resource → `true`) decides whether the user
can *reach* the third state; setting it to `false` keeps the nullable value
while making the control two-state.

## Captions and wording

Labels, hints and validation messages are per-field resources — a field reads
its own `<basePath>.label`, `<basePath>.hint`, `<basePath>.validators`. But the
widgets also show a few dozen strings that belong to no field in particular: the
`Cancel` / `Done` on a Cupertino modal sheet, the `Choose…` on an empty picker,
the `Open date picker` tooltip, the `Form Errors` banner heading. Those resolve
through **`TomFormLabels`**, one static per caption:

```dart
Text(TomFormLabels.cancel(field.basePath))
```

Each call resolves in three tiers — `<basePath>.<key>` first, then the bare
`<key>`, then the built-in English. The middle tier is the point: an application
writes `form.cancel` **once** and every modal sheet in both field families
follows it, while a single field that wants different wording still overrides it
alone.

```dart
TomTextResourceProvider.setAppResourceProvider(
  TomTextResourceProvider.from({
    'form': {'cancel': 'Abbrechen', 'done': 'Fertig', 'choose': 'Bitte wählen…'},
    // …and one picker that words it differently:
    'country': {'form': {'choose': 'Land auswählen'}},
  }),
);
```

The keys are listed in the class's own dartdoc; the vocabulary covers the modal
buttons, the picker and search placeholders, the null sentinel, the range
captions, the date/time picker tooltips, the required-field suffix, the error
banner and row-error captions, and the unsaved-changes prompt. Two take
parameters: `form.formatHint` takes `${pattern}`, and the row-error caption
takes `${count}`. The row-error caption is a **count text**: one entry per
plural form of the language under `form.rowErrors` (`form.rowErrors.one` and
`form.rowErrors.other` in English, `few` and `many` where a language has them),
so a language whose plural rule differs from English is served too.

A caption that already has a key of its own is deliberately *not* routed here.
A list toolbar's `Add` resolves under `<listPath>.add.label`, a reorder handle's
tooltip under `<handlePath>.tooltip`, a boolean field's `On` / `Off` under
`<basePath>.onLabel` / `.offLabel` — those are per-instance affordances whose
wording differs between two lists on the same page, so an application-wide tier
would be the wrong default for them.

`TomFileLabels` is the same façade for the file widgets. The division between
the two is by vocabulary rather than by widget: a caption that only ever appears
beside a file (`file.choose`, `file.uploading`) lives there, a caption any field
might show (`form.cancel`, `form.done`) lives in `TomFormLabels`.

## Text keys per field

What each field, list form and list toolbar reads under its own resource path
is data: `tomFormFieldTextKeys` (the forms' counterpart of the wrappers'
`tomWrapperTextKeys`), a map from class name to `TomTextKey`s. A tool that
checks a resource file reads it there, or as data in
`lib/resources/tom_flutter_ui_text_keys.json` (`formFields`), and
`tom_flutter_ui_forms/test/forms/form_text_keys_test.dart` holds it to the code. Which classes each
factory method of `TomFormFieldFamily` builds is data too:
`tomFormFieldFamilyClasses` (`formFieldFamily` in the data file), the Material
class and the Cupertino one per method, so a tool that sees only
`family.stringInput('name', ...)` knows the keys of what it builds.

A field renders the texts it reads with its `params` (`TomField.params`,
`${name}`; a value may be a function without arguments), as every widget of
the package does with its own: `TomFormStringInput('name', '', form: this,
params: {'kind': 'customer'})` with `"label": "Name of the ${kind}"`. The list
forms and the list toolbar take `params` for their texts too. The shared
captions below and validation messages carry their own parameters.

A field reads its keys at `<field path>.<suffix>`: the form's path and the
field's `tomId` (`customer.name.label`). Every key is optional: an explicit
value given in code wins, and without either the field shows no such text. A
field key does not fall back to a global one: `customer.name.label` is the only
key the label is read from, and a field without it shows its `tomId` where a
label is needed (an error list). Only the shared captions above fall back
(`<field path>.form.cancel`, then `form.cancel`, then the built-in English), and
validation messages (`<field path>.error.required`, then `error.required`, then
the key itself).

A **text** is shown and translated; a **setting** is read through the text
resources and never shown: `validators` (the resource-declared validators,
`required,minLength:8`), a text input's date or time format, a list form's
expansion policy. Every concrete field class is listed.

| Class | Texts | Settings |
| --- | --- | --- |
| `TomCupertinoFormBoolSwitch` | `label`, `description` | `validators` |
| `TomCupertinoFormBoolToggle` | `label`, `description`, `onLabel`, `offLabel` | `validators` |
| `TomCupertinoFormCurrencyDoubleInput` | `label`, `hint`, `description` | `validators` |
| `TomCupertinoFormDatePicker` | `label`, `description` | `validators` |
| `TomCupertinoFormDateRangePicker` | `label`, `description` | `validators` |
| `TomCupertinoFormDateTimePicker` | `label`, `description` | `validators` |
| `TomCupertinoFormDoubleInput` | `label`, `hint`, `description` | `validators` |
| `TomCupertinoFormDurationPicker` | `label`, `description` | `validators` |
| `TomCupertinoFormEnumPicker` | `label`, `description` | `validators` |
| `TomCupertinoFormEnumSegmented` | `label`, `description` | `validators` |
| `TomCupertinoFormFileThumbnail` | `label`, `description` | `validators` |
| `TomCupertinoFormFileUpload` | `label`, `description` | `validators` |
| `TomCupertinoFormIntInput` | `label`, `hint`, `description` | `validators` |
| `TomCupertinoFormIntPicker` | `label`, `hint`, `description` | `validators` |
| `TomCupertinoFormLookupSheet` | `label`, `description` | `validators` |
| `TomCupertinoFormNDateInput` | `label`, `hint`, `description`, `nullDisplay` | `validators` |
| `TomCupertinoFormNDoubleInput` | `label`, `hint`, `description`, `nullDisplay` | `validators` |
| `TomCupertinoFormNIntInput` | `label`, `hint`, `description`, `nullDisplay` | `validators` |
| `TomCupertinoFormNStringInput` | `label`, `hint`, `description`, `nullDisplay` | `validators` |
| `TomCupertinoFormNullableBoolToggle` | `label`, `description`, `onLabel`, `offLabel`, `nullLabel` | `validators` |
| `TomCupertinoFormObjectPicker` | `label`, `description` | `validators` |
| `TomCupertinoFormSearchInput` | `label`, `hint`, `description` | `validators` |
| `TomCupertinoFormStringInput` | `label`, `hint`, `description` | `validators` |
| `TomCupertinoFormStringListCheckedPicker` | `label`, `hint`, `description` | `validators` |
| `TomCupertinoFormStringPicker` | `label`, `hint`, `description` | `validators` |
| `TomCupertinoFormStringSearchInput` | `label`, `hint`, `description` | `validators` |
| `TomCupertinoFormStringSegmented` | `label`, `hint`, `description` | `validators` |
| `TomCupertinoFormTimePicker` | `label`, `description` | `validators` |
| `TomExpandableListForm` | `empty` | `policy` |
| `TomFormBoolCheckbox` | `label`, `description` | `validators` |
| `TomFormBoolSwitch` | `label`, `description` | `validators` |
| `TomFormBoolToggle` | `label`, `description`, `onLabel`, `offLabel` | `validators` |
| `TomFormCurrencyDoubleInput` | `label`, `hint`, `description` | `validators` |
| `TomFormDateCalendar` | `label`, `description` | `validators` |
| `TomFormDatePicker` | `label`, `description` | `validators` |
| `TomFormDateRangePicker` | `label`, `description` | `validators` |
| `TomFormDateTextInput` | `label`, `description`, `dateHint` | `dateFormat`, `validators` |
| `TomFormDateTimePicker` | `label`, `description` | `validators` |
| `TomFormDateTimeTextInput` | `label`, `description`, `dateTimeHint` | `dateTimeFormat`, `validators` |
| `TomFormDoubleInput` | `label`, `hint`, `description` | `validators` |
| `TomFormDoubleRangeSlider` | `label`, `description` | `validators` |
| `TomFormDoubleSlider` | `label`, `hint`, `description` | `validators` |
| `TomFormDurationInput` | `label`, `description` | `validators` |
| `TomFormEnumDropdown` | `label`, `description` | `validators` |
| `TomFormEnumFilterChips` | `label`, `description` | `validators` |
| `TomFormEnumRadioGroup` | `label`, `description` | `validators` |
| `TomFormEnumSegmented` | `label`, `description` | `validators` |
| `TomFormFileDropzone` | `label`, `description` | `validators` |
| `TomFormFileThumbnail` | `label`, `description` | `validators` |
| `TomFormFileUpload` | `label`, `description` | `validators` |
| `TomFormIntFilterChips` | `label`, `description` | `validators` |
| `TomFormIntInput` | `label`, `hint`, `description` | `validators` |
| `TomFormIntRangeSlider` | `label`, `description` | `validators` |
| `TomFormIntSlider` | `label`, `hint`, `description` | `validators` |
| `TomFormIntStepper` | `label`, `hint`, `description` | `validators` |
| `TomFormLookupDialog` | `label`, `description` | `validators` |
| `TomFormNDateInput` | `label`, `hint`, `description`, `nullDisplay` | `validators` |
| `TomFormNDoubleInput` | `label`, `hint`, `description`, `nullDisplay` | `validators` |
| `TomFormNEnumDropdown` | `label`, `hint`, `description`, `nullDisplay` | `validators` |
| `TomFormNIntInput` | `label`, `hint`, `description`, `nullDisplay` | `validators` |
| `TomFormNStringInput` | `label`, `hint`, `description`, `nullDisplay` | `validators` |
| `TomFormNullableBoolCheckbox` | `label`, `description` | `validators` |
| `TomFormObjectDropdown` | `label`, `description` | `validators` |
| `TomFormObjectFilterChips` | `label`, `description` | `validators` |
| `TomFormPercentDoubleInput` | `label`, `hint`, `description` | `validators` |
| `TomFormSearchInput` | `label`, `hint`, `description` | `validators` |
| `TomFormStringChoiceChips` | `label`, `hint`, `description` | `validators` |
| `TomFormStringDropdown` | `label`, `hint`, `description` | `validators` |
| `TomFormStringFilterChips` | `label`, `description` | `validators` |
| `TomFormStringInput` | `label`, `hint`, `description` | `validators` |
| `TomFormStringMultiCheckbox` | `label`, `description` | `validators` |
| `TomFormStringRadioGroup` | `label`, `hint`, `description` | `validators` |
| `TomFormStringSegmented` | `label`, `hint`, `description` | `validators` |
| `TomFormTimePicker` | `label`, `description` | `validators` |
| `TomFormTimeTextInput` | `label`, `description`, `timeHint` | `timeFormat`, `validators` |
| `TomInlineListForm` | `empty` | — |
| `TomListFormToolbar` | `add.label`, `add.tooltip`, `moveDown.label`, `moveDown.tooltip`, `moveUp.label`, `moveUp.tooltip`, `remove.label`, `remove.tooltip` | — |
| `TomListRowMoveButtons` | `moveDown.tooltip`, `moveUp.tooltip` | — |
| `TomMasterDetailListForm` | `empty` | — |
| `TomReorderHandle` | `tooltip` | — |
| `TomTextFormFieldBase` | `label`, `hint`, `helper` | `validators` |

## File fields

A file field is the one field whose value does not live in the form: it holds a
*reference* — a name, a size, and once stored the key the server generated —
while the bytes travel a separate path. That path has its own plumbing:
`TomFilePickerRegistry` (the application's one picker adaptor, which is why this
package depends on no picker plugin), `TomFileTransferController` (streaming
upload/download with progress, cancel and retry over the kernel's
`TomFileTransferClient`), and `TomFileTransferIndicator`.

See [`forms_file_fields.md`](forms_file_fields.md) for the whole path, and
[`tom_flutter_ui_forms/example/forms/file_fields_example.dart`](../../tom_flutter_ui_forms/example/forms/file_fields_example.dart)
for a runnable walkthrough that needs neither a server nor a picker package.

## List and master-detail forms

For repeating data the module provides sub-form collections: `TomListForm` (the
base add/remove/reorder model), `TomInlineListForm`, `TomExpandableListForm`,
and `TomMasterDetailListForm`, with supporting widgets (toolbar, move/reorder
controls). They fire the `ListItem*` events above so the surrounding UI can
react to structural changes.

A list-form is declared beside the parent's fields and bound to a `TomList`
member of the parent's business object when that object arrives:

```dart
class OrderForm extends TomForm<Order> {
  OrderForm() : super(formId: 'order');

  late final orderNumber = TomFormStringInput('orderNumber', '', form: this);

  late final items = TomListForm<OrderItem, OrderItemForm>(
    listId: 'items',
    formFactory: (index) => OrderItemForm(),
    parentForm: this,
  );

  @override
  void onBound() => items.bind(currentBinding!.items);
}
```

Two things about that declaration are easy to get wrong:

- **`parentForm` is what makes the list part of the parent's lifecycle.** A
  `TomListForm` is not a `TomObject`, so the parent's reflective member scan
  cannot find it the way it finds fields; passing `parentForm` registers it
  explicitly, and only then do the parent's `validate` / `save` / `discard` /
  `isDirty` / `unbind` fan out into the rows, and only then do the `ListItem*`
  events bubble onto the parent's bus.
- **Every row sub-form shares the list's `listId` as its `formId`**, by
  convention rather than by accident: resource lookups resolve to
  `order.items.quantity.label` for every row instead of one indexed key per
  item, so a caption is written once and a hundred rows show it.

### `createItem` is required as soon as the list is bound

`add()` and `insert()` always create a sub-form, but against a *bound* list they
must also create the business object that sub-form will wrap — and only the
application knows how to make one. `TomListForm.createItem()` therefore throws
`UnsupportedError` by default:

```dart
class OrderItemListForm extends TomListForm<OrderItem, OrderItemForm> {
  OrderItemListForm({TomForm? parentForm})
      : super(
          listId: 'items',
          formFactory: (index) => OrderItemForm(),
          parentForm: parentForm,
        );

  @override
  OrderItem createItem() => OrderItem();
}
```

The override is only needed for that one path. A list-form that is never bound
— or one whose rows are all pre-instantiated in the bound list before `bind()`
— never reaches `createItem`, which is why the omission usually surfaces late,
the first time a user presses **Add**.

The matching list-level validation hook is `validateList()`, which returns
resource keys rather than `TomFormValidationError`s and runs after every row has
validated; it is where "at least one item" and cross-row duplicate checks go.

### Authorization is per list, not per row

`TomListFormToolbar` gates itself on a `TomPolicyNodeBase` at its base path —
`none` hides the toolbar, `disabled` greys every button, `read` gives readonly
treatment — and each button then consults its own sub-resource
(`<basePath>.add`, `.remove`, `.moveUp`, `.moveDown`), where `none` hides it
whatever `showAdd`/`showRemove`/… said and `disabled` or `read` renders it
without an `onPressed`.

That decision is taken once for the toolbar, so it applies to *every* row:
per-row authorization is not supported by design. To vary access by row,
authorize the individual fields of the row sub-form through the field widgets
themselves.

See [`tom_ui_list_forms.md`](tom_ui_list_forms.md) for the full treatment —
lifecycle and dirty propagation, the three renderers side by side and how to
choose between them, nested lists, and the patterns the layer deliberately does
not solve.

## Dependencies

| Dependency | Kind | Imported by | For |
| --- | --- | --- | --- |
| `dart:async` | dart | 18 of 75 files | `Future`, `FutureOr`, `Stream`, `StreamController`, `StreamSubscription`, `Timer` |
| `dart:io` | dart | `files/file_opener_io.dart` | `File`, `FileSystemException` |
| `dart:typed_data` | dart | `fields/tom_form_file_field.dart`, `files/tom_file_transfer_controller.dart`, `form_field_family.dart` | `Uint8List` |
| `cupertino_ui` | package | 10 of 75 files | the Cupertino field widgets |
| `flutter` | package | 12 of 75 files | `widgets.dart`, `services.dart` and `foundation.dart` — the input formatters and the framework below the design languages |
| `material_ui` | package | 43 of 75 files | the Material field widgets and `InputDecoration` |
| `tom_core_kernel_base` | package | 43 of 75 files | `TomClass`/reflection, `TomScope`, `TomObject`/observables, and the authorization types (`TomAuthState`, `TomAuthorizer`, `TomUIStateController`, …) |
| [actions](actions.md) | module | `tom_form.dart` | `TomAction`, `TomActionController` |
| [resource_auth](resource_auth.md) | module | `style/tom_form_style_scope.dart` | `TomUIColors` |
| [theme](theme.md) | module | 10 of 75 files | `TomTapTarget` (the Cupertino fields' tiles, the expandable list's rows) and `TomContrast` (`TomThemeSpec`'s contrast report and derived themes) |
| [widget_base](widget_base.md) | module | 36 of 75 files | `TomAuthLayers`, `TomContainerBase`, `TomCtr`, `TomImageBase`, `TomListBase`, `TomScopePath` |

> The model, validation, selectable-source, event, and style-value surfaces are
> pure logic and need no widget tree, but the package barrel pulls in
> `flutter/material` (→ `dart:ui`), so run the example under the Flutter
> toolchain — see
> [`tom_flutter_ui_forms/example/forms/forms_example.dart`](../../tom_flutter_ui_forms/example/forms/forms_example.dart),
> exercised by `flutter test`.
