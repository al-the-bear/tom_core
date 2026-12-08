# Widget Base Module

`widget_base/` is the foundational layer of `tom_flutter_ui`. Every other
module — `widgets/`, `forms/`, `custom/`, `actions/` — builds on the base
classes, the widget-family taxonomy, the scope-propagation widgets, and the
resource-resolution helpers defined here.

A Tom widget differs from a plain Flutter widget in three ways, all introduced
in this module:

1. **Identity & scope** — it carries a `tomId` and resolves a canonical
   resource `basePath` from the active `TomScope`.
2. **Authorization** — it passes through a four-state authorization gate before
   it ever renders.
3. **Resource binding** — its colours, icons, text, and styles are resolved
   from the kernel's resource provider rather than hard-coded.

## Table of Contents

- [Overview](#overview)
- [The node hierarchy](#the-node-hierarchy)
- [Authorization enforcement](#authorization-enforcement)
  - [Rebuilding when the grades change](#rebuilding-when-the-grades-change)
- [The widget-family taxonomy](#the-widget-family-taxonomy)
- [Scope propagation](#scope-propagation)
- [Screen-element providers](#screen-element-providers)
- [Path composition: `TomScopePath`](#path-composition-tomscopepath)
- [Resource resolution: `TomCtr`](#resource-resolution-tomctr)
- [Style resolution: `TomStyleResolvers`](#style-resolution-tomstyleresolvers)
- [Dependencies](#dependencies)

---

## Overview

The symbol list has two homes, and each answers a different question:

- [`lib/src/widget_base/readme.md`](../lib/src/widget_base/readme.md) — every
  public type and static with its **responsibility**, grouped by what a caller
  is trying to do. Held complete by `test/module_readme_inventory_test.dart`.
- [`doc/api/api_summary_widget_base.md`](api/api_summary_widget_base.md) — the
  same surface with its **signatures**, defaults and return nullability, a
  section per type. Held complete by the same test.

This page is neither. It explains how the chain fits together and why each
piece is where it is, which is what a third copy of the symbol list would
crowd out. One name worth placing before the explanation starts:
`TomAuthorizable` is the kernel's, not this module's — `TomWidgetSurface`
implements it and adds the fourth member.

## The node hierarchy

```
TomWidgetSurface                   tomId + tomGroup + basePath + effectiveAuthState
   │
StatelessWidget
   └── TomNodeBase                 identity + scope + basePath  (implements TomWidgetSurface)
         └── TomPolicyNodeBase     authorization gate (build → buildContent/…)
               └── TomFamilyBase   common supertype of the family bases
                     ├── TomButtonBase      the button family
                     ├── TomInputBase       the input family
                     ├── TomSelectBase      the select family
                     ├── … (20 branch bases, one per family)
                     └── TomBuilderBase     the builder family
```

A concrete widget (in `widgets/`, and a handful in `forms/`) extends the branch
base for its family and implements `buildContent(context)` — never `build`.
Most of `forms/` does not appear here at all: its fields descend from
`TomField<T>`, not from `TomFamilyBase` — see
[the taxonomy](#the-widget-family-taxonomy). Construction
resolves `basePath` through
[`TomScopePath.resolve`](#path-composition-tomscopepath) and, if a `tomGroup`
was supplied, registers the widget with that group. `basePath` is computed in
the constructor, so it is readable on a node that has never been built —
[`tom_flutter_ui_forms/example/widget_base/widget_base_nodes_example.dart`](../../tom_flutter_ui_forms/example/widget_base/widget_base_nodes_example.dart)
composes a nested provider and prints the paths that come out.

### The two routes to the surface

Extending `TomNodeBase` is the usual route, but not the only one, because some
Flutter parents type-check their children: `Flex` accepts an `Expanded`, `TabBar`
looks for a `Tab`, `Table` wants a `TableCell`. A wrapper for one of those has
to *be* the Flutter subtype, so it cannot also extend `TomNodeBase`. Seventeen
of the kit's widgets are in that position; they extend their Flutter original
and mix in
[`TomWidgetMixin`](#authorization-enforcement) instead.

`TomWidgetSurface` is what makes the two routes one contract. It is an
`abstract interface` declaring the four members a Tom wrapper adds over the
Flutter widget it delegates to — `tomId`, `tomGroup`, `basePath` and
`effectiveAuthState` — and both routes implement it. Three of the four come
from the kernel's `TomAuthorizable`, which `TomWidgetSurface` extends; the
fourth, `basePath`, cannot, because resolving a path reads the ambient
`TomScope` and that is a Flutter-side concern.

The interface earns its place by what it *forbids*. A `basePath` declared on
each route separately and required by neither — a field on `TomNodeBase`, a
getter on `TomWidgetMixin` — would let a wrapper take a `tomId`, resolve
nothing, compile, read as gated at the call site and show to everyone. With a
single supertype naming all four members, the conformance
suite can enumerate the kit against it: `test/widgets/widget_conformance_test.dart`
builds all 291 widgets and asserts each one resolves its own path, belongs to
a family (or is one of the seventeen), and answers all four authorization states
from that path. A wrapper that skips the surface cannot be added to the suite's
registry — the factory type refuses it — and one that is added to the kit but
not to the registry fails the suite.

## Authorization enforcement

`TomPolicyNodeBase.build` runs the widget inside its construction-time scope and
resolves the effective `TomAuthState` by combining, in order:

1. **Resource auth** — `TomAuthorization.resolveAuth(basePath)` (`full` when no
   `basePath`).
2. **Group auth** — `tomGroup.applyMode(state, constructionScope)` when the
   widget is a group member. The scope is passed rather than left to
   `TomScope.current` so the group resolves in the same frame `basePath` was
   built from. `build` re-enters that frame anyway, so this only shows up when
   the state is read from outside a build — which is exactly what
   `TomAuthorizationGroup.members` and the inspection getters defined on it do.
3. **Per-widget `authorizer`** — `authorizer.effectiveAuth(state)` when set.
4. **`uiStateController`** — a build-time narrowing callback (can only narrow,
   never widen).

Resource and group together establish what is *granted*; the authorizer and the
controller then narrow it. The controller runs last because `applyMode` widens
under `controlsNarrowest` and replaces outright under `controlsAll` — a group
applied afterwards would undo the narrowing the controller just performed.

`resolveEffectiveAuth()` is public and takes no `BuildContext`, so the whole
gate can be exercised on a constructed node without a widget tree — which is
how
[`tom_flutter_ui_forms/example/widget_base/widget_base_nodes_example.dart`](../../tom_flutter_ui_forms/example/widget_base/widget_base_nodes_example.dart)
walks one layer at a time: a resource grant, a group ceiling that narrows it,
an authorizer that overrides it, and a controller that cannot widen it back.

The resolved state selects the render path:

| `TomAuthState` | Rendered as |
| -------------- | ----------- |
| `none` | `SizedBox.shrink()` — removed from layout |
| `disabled` | `buildDisabled` — the `disabledStyle` from the nearest `TomThemeScope` (default: `AbsorbPointer` + 0.38 opacity) |
| `read` | `buildReadonly` — the `readonlyStyle` from the nearest `TomThemeScope` (default: `AbsorbPointer` + 0.6 opacity) |
| `full` | `buildContent` — normal rendering |

Subclasses may override `buildReadonly` / `buildDisabled` for a richer treatment
but always provide `buildContent`. That is why this switch does not delegate to
`TomTheme.applyAuthState` the way `TomWidgetMixin.applyAuthState` does: the
hooks are override points, and only their *default* bodies resolve from the
theme. The two enforcement points share the styling one level down — the same
`TomStateStyle` pair — rather than sharing the dispatch.

### Rebuilding when the grades change

The grades are read while building, so they change on screen when the widgets
build again. The kernel announces that the answers of
`TomAuthorization.resolveAuth` may have changed with
`TomAuthorization.refresh()`: after a sign-in or sign-out, new roles or a
reloaded policy. Installing another adapter refreshes too.
`TomAuthorizationScope`, placed once near the root, turns that announcement
into a rebuild of its whole subtree:

```dart
runApp(TomAuthorizationScope(child: MyApp()));

// when the session changes:
session.principal = signedIn;
TomAuthorization.refresh();
```

- **Every element below the scope rebuilds**, as a hot reload does. A widget
  that reads its grade in `build` registers with nothing, so nothing narrower
  could be notified. A refresh is rare, so one full rebuild is cheap enough.
- **A refresh during a build** (an adapter installed by a widget's build) is
  applied after the frame.
- **No grade is kept past a refresh:** every Tom widget, form, action, list
  toolbar and container reads its grade while building. A widget that keeps
  something derived from a grade outside its build reads
  `TomAuthorizationScope.revisionOf(context)`, which makes it depend on the
  revision, and recomputes when the revision changes.

## The widget-family taxonomy

A widget's behavioural family — what it is *for*, not what it looks like — is
the branch base it extends, so cross-cutting tools (layout engines, action
wiring, ACL builders) can reason about widgets generically with a type test:
`widget is TomButtonBase`. There is no tag or value to read; the type hierarchy
is the classification.

`TomFamilyBase` is the common supertype of the twenty branch bases and declares
no members of its own. The bases are `TomButtonBase`, `TomInputBase`,
`TomSelectBase`, `TomToggleBase`, `TomSliderBase`, `TomContainerBase`,
`TomDialogBase`, `TomTableBase`, `TomLabelBase`, `TomImageBase`,
`TomNavigationBase`, `TomProgressBase`, `TomChipBase`, `TomListBase`,
`TomTreeBase`, `TomSliverBase`, `TomAnimatedBase`, `TomEffectBase`,
`TomInteractionBase` and `TomBuilderBase`, and each has concrete subclasses in
`widgets/`. No branch base extends another, so every widget that extends one
belongs to exactly one family; `widget is TomFamilyBase` tells whether a widget
belongs to a family at all.

The forms module has no family. Its fields descend from
`TomField<T> extends TomObject<T>`, a kernel observable rendered through
`TomFieldWidgetAdapter`, so a form field is not a `TomFamilyBase`.
(`TomTextFormFieldBase` is on the `TomField` side too, despite the `-Base`
suffix; the handful of genuine widgets in `forms/`, such as `TomReorderHandle`,
extend ordinary branch bases like `TomImageBase`.)
[The ACL/layout design](container_widget_resources_authorization.md) §12.2
describes a further, form-oriented classification as a design intent; no type
in the package carries it.

`tom_flutter_ui_forms/test/widget_base/tom_family_base_test.dart` pins the twenty bases, that each
is a `TomFamilyBase`, and that each widget belongs to exactly the one family it
extends.
[`tom_flutter_ui_forms/example/widget_base/widget_base_nodes_example.dart`](../../tom_flutter_ui_forms/example/widget_base/widget_base_nodes_example.dart)
shows the type test on two concrete widgets — `is TomLabelBase` and
`is TomButtonBase`.

## Scope propagation

`TomScope` (from the kernel) is a zone-like ambient context that supplies the
resource path prefix. Tom widgets capture `TomScope.current` at construction and
re-enter it at build, so widgets built lazily (inside `builder` callbacks, after
async gaps) still resolve against the scope they were declared in.

For **non-Tom** wrappers — demo pages, screen containers, layout shells — that
hold Tom widgets but have no `tomId` of their own, extend:

- `TomStatelessWidget` (implement `buildContent`), or
- `TomStatefulWidget` + `TomState` (implement `buildContent` on the state).

`TomNodeBase` subclasses handle scope propagation themselves; the scope widgets
are only for the gaps between them.

## Screen-element providers

A screen-element provider declares all of a screen's widgets as typed fields and
exposes a `scope`. With `@tomReflect`, reflection discovers the field list — no
manual registration.

- `TomScreenElementsProvider` is the interface (just `TomScope get scope`).
- `TomScreenElementsProviderBase` *is* a `TomScope` (via `TomScopeMixin`), so
  passing `scope: this` to child widgets nests them under the provider's path.
  Nesting providers chains scopes automatically:

  ```
  demo23.order.submit
  demo23.order.details.name
  ```

  where `order` and `details` are nested provider scope segments under the
  `demo23` zone scope.
- A provider constructed with **no scope id** contributes no segment: it passes
  through to the surrounding scope, so its path and the path of everything it
  declares are exactly the surrounding one. That is the shape of a root screen
  provider — inside a `TomScope.withScope('demo23')` zone it resolves under
  `demo23`, and outside any zone it resolves under the root scope, whose path
  is empty, so its widgets address their resources by bare id.

## Path composition: `TomScopePath`

A canonical resource path is `<scopePath>.<tomId>`, with the separator dropped
when the scope path is empty — a widget at the root addresses its resources by
its bare id, not by `.id`. `TomScopePath` is the one place that rule is written
down. Everything that addresses the resource tree goes through it: resource
lookups, `TomAuthorization` policy lookups and group registration all name the
same paths, so a widget that composed its path even slightly differently from
its neighbours would read a bundle belonging to something else while rendering
perfectly.

| Method | Parent | Id | Returns |
| ------ | ------ | -- | ------- |
| `join(parentPath, tomId)` | `String` | `String` | `String` |
| `qualify(tomId, [scope])` | `TomScope?` | `String` | `String` |
| `resolve(tomId, [scope])` | `TomScope?` | `String?` | `String?` |

`join` is the rule — it forwards to the kernel's `TomScope.joinPath`, so the
paths a text read outside widgets builds (`TomTexts`) follow it too; `qualify`
and `resolve` resolve a scope down to its path and hand it over, so a change to
the composition lands in exactly one place.
`resolve` is the widget-facing form — a node without a `tomId` has no path at
all, and `null` is what makes the `TomCtr` accessors return their defaults
rather than look up the empty string.

The class holds **no Flutter dependency**, and that is what places it here
rather than on `TomCtr`. `TomNodeBase` needs the path in its initialiser list,
and `TomCtr` reaches into `widgets/` for its default-widget helpers — a base
class that called `TomCtr` would depend on the layer built on top of it.
`TomCtr.resolvePath` remains as a one-line forwarder, because that is where the
widget layer already looks for path helpers and a delegation cannot drift from
what it delegates to.

Two callers legitimately need the raw scope path instead: `TomForm` derives a
field's base path from either its form's `basePath` or the ambient scope path —
a `String` either way, so it uses `join` — and `AclContainer` builds
*multi-segment* policy paths whose middle segments are opt-in (`idScope`),
which is a different rule rather than this one with extra steps. Both are named
in the allowlist that `test/widget_base/scope_path_test.dart` holds the module
to; every other file in `lib/` is forbidden from reading `getScopePath()` or
interpolating a scope path into an id.

## Resource resolution: `TomCtr`

`TomCtr` is the single entry point for reading values out of the kernel's
`TomTextResourceProvider`. Every method takes a `basePath` and an optional
`suffix` appended with a dot (`text(path, 'label')` → key `path.label`).

| Group | Methods |
| ----- | ------- |
| Path | `resolvePath(tomId, [scope])` (forwards to [`TomScopePath.resolve`](#path-composition-tomscopepath)), `childTomId(tomId, suffix)` |
| Text | `text`, `textOrNull`, `textOrFail`, `exists` |
| Colour | `color`, `colorOrFail` (resolved via `TomUIColors`) |
| Icon | `icon`, `iconOrFail` (resolved via `TomUIIcons`) |
| Numeric | `doubleVal`, `doubleOrFail`, `intVal`, `intOrFail` |
| Bool | `boolVal` |
| Insets | `edgeInsets` (number / array / map forms, via `TomStyleResolvers.parseEdgeInsets`) |
| Generic | `value`, `list`, `map` |
| Composite | `textStyle`, `inputBorder`, `widgetStateColor`, `breakpointed<T>` |

The plain variants return `null` (or the key string, for `text`, as a
development indicator) when nothing resolves.

The three text readers render the text they read in the kernel's text
language (`TomTextTemplate`; reference: the kernel's
`doc/resources/text_language.md`), with the text's own key, so a label can
take parameters (`${name}`), import another text (`@{common.save}`,
`@{.sibling}`), read the resource context (`#{stage}`) and hold conditions.
A text without a marker is answered as it is.

Parameters are passed as `text(path, 'doneMessage', {'from': a, 'to': b})`,
`textOrNull(path, 'doneMessage', params)` and `textOrFail(path, 'label',
params: ...)`. Because `suffix` is an optional positional parameter, `params`
is the third positional one for `text` and `textOrNull`. A parameter without a
value stays as written, and an inserted value is never rendered again. Nothing
in the package fills a text by hand: the form and file captions, the
validation messages and the principal picker go through these readers, and
`tom_flutter_ui_forms/test/widget_base/tom_ctr_text_params_test.dart` refuses a hand-written
`replaceAll` fill anywhere in `lib/`.

Every one of them returns **data**, never a widget — that is the line that keeps
`TomCtr` in this layer. The two helpers that build the `TomText` filling an
unclaimed `child:` slot are `TomText.defaultFor` and `TomText.defaultOrEmpty`,
and they live in `lib/src/widgets/labels/` with the eight slots that call them.
Hosting them here made `widget_base/` import `widgets/` — a foundation
depending on three of its own siblings by routing through the layer built on
top of them. The arrow now points down by construction: `widget_base` is in
`tom_flutter_ui_forms`, which cannot import `tom_flutter_ui`, and
`tom_flutter_ui_forms/test/supply_chain_test.dart` holds that it does not. `childTomId` stays because it composes the *id*, which
is a `String`, and is the half of the job this layer is allowed to do.

The five `…OrFail` variants are for values a widget genuinely cannot render
without, and they can fail for two independent reasons: there is no `tomId`, so
there is no key to look up at all; or there is a key and nothing is installed at
it. **They agree on the first and disagree on the second.**

| Variant | No `tomId` | Key present, resource absent | Resource present but unusable |
| ------- | ---------- | ---------------------------- | ----------------------------- |
| `textOrFail` | throws `StateError` | **returns the key**, e.g. `'w.label'` | — (any resource reads as text) |
| `colorOrFail` | throws `StateError` | throws `StateError` | throws `StateError` |
| `iconOrFail` | throws `StateError` | throws `StateError` | throws `StateError` |
| `doubleOrFail` | throws `StateError` | throws `StateError` | throws `StateError` |
| `intOrFail` | throws `StateError` | throws `StateError` | throws `StateError` |

Which accessors have a variant at all is a rule, not a history: **an accessor
gets an `…OrFail` when the resource it reads can be a widget's only source for
a required parameter that has no default.** Each of the five reaches such a
parameter — a button's label, a `ColoredBox.color`, the icon that *is* a
`TomIconButton`, an `Opacity.opacity`, a `RotatedBox.quarterTurns`. Two groups
are left out for reasons of their own, and both would look arbitrary without
this sentence:

- `boolVal` and `edgeInsets` read parameters Flutter always defaults, so a
  resource *overrides* a value rather than supplying one, and its absence is
  never a failure. Every `boolVal` call in this package reads
  `boolVal(...) ?? someDefault`, which is what that looks like in practice.
- `value`, `list` and `map` are the raw escape hatches. `TomCtr` is not told
  what a caller means to do with a `List`, so it cannot decide what "unusable"
  would be; only the call site can.

`textOrFail` is the member whose behaviour its name does not announce, and the
difference is deliberate rather than an oversight. A missing label painted as
`checkout.submit.label` makes a missing translation obvious on screen during
development, where an exception would only say that *something* was absent;
`getText` on the group mixin answers the same way for the same reason (see
[Groups](groups.md)). So the useful reading of the name is "fails when there is
nothing to look up", not "fails when the lookup finds nothing" — and a caller
who needs a required label to fail loudly must check `exists` first, because
`textOrFail` will not do it.

A third exit is unique to `textOrFail`: passing `supersededBy` a non-null widget
returns `''` without consulting anything, including in the null-`tomId` case.
The text is not going to be rendered, so there is nothing to require.

`tom_flutter_ui_forms/test/widget_base/tom_ctr_helpers_test.dart` asserts all five variants against
both conditions in one place, so the asymmetry is a stated contract rather than
an accident of five separate methods. The same file scans the source for the
`…OrFail` set and holds it to exactly those five, and to the presence of the
five accessors the rule deliberately leaves unpartnered — so a sixth variant
added without re-reading the rule fails, and the paragraph above cannot drift
away from the class it describes.

`widgetStateColor` reads a default colour at its own key and per-state
overrides beneath `<key>.states.<name>`, for the eight names `hovered`,
`focused`, `pressed`, `selected`, `disabled`, `error`, `dragged` and
`scrolledUnder`. A control is regularly in more than one of those states at
once — a pointer resting on a disabled button is both `hovered` and `disabled`
— so the resolver ranks them and returns the highest:

```text
disabled > error > dragged > pressed > selected > focused > hovered > scrolledUnder
```

Conditions outrank interactions: being unavailable or invalid is a fact about
the control that a passing pointer must not paint over. Within the interactions
the more committed act wins — a drag is a press that went somewhere, a press is
a stronger statement of intent than focus, and focus persists where hover is
merely wherever the pointer happens to be. Two ranks differ from Material,
deliberately: Flutter's own resolvers put `hovered` above `focused` and give
`error` no rank at all.

The ranking applies only to the states a bundle actually defines. A bundle that
colours hover alone paints the hover colour on a control that is hovered *and*
disabled — the higher rank is absent, not silently defaulted. When no ranked
state matches, the default colour applies; with neither a default nor any state
override the method returns `null`, and a bundle that defines state colours but
no default falls back to opaque black for the unmatched case.

## Style resolution: `TomStyleResolvers`

`TomStyleResolvers` parses complex Material objects from JSON resources. Each
type has a pure `parse…(value)` form (testable without installed resources) and
a `resolve…(basePath, suffix)` form that reads the resource first. The path is
nullable, as a widget's `basePath` is — it is `null` exactly when the widget has
no `tomId` — and a `null` path resolves to `null`, as it does in `TomCtr`. A
widget passes its `basePath` straight through, with no guard of its own.

What separates it from `TomCtr` is that input, not the imports: both classes
require the Material library (see [Dependencies](#dependencies)), so that could
never have told them apart. The boundary is the resource provider — `TomCtr` is
the one place that reads it, turning a key into a raw value, while
`TomStyleResolvers` turns an already-decoded value into a composite Flutter
object. It is the *provider* dependency that runs one way, not the reference
between the two classes: every `resolve…` makes exactly one `TomCtr` call and
hands the result to the matching `parse…`, while no `parse…` mentions `TomCtr`
at all. A new helper belongs here when it assembles a Flutter object out of a
decoded value, and in `TomCtr` when it reaches the provider for one — and in
exactly one of the two.

Two parsers have their resolver on the other side of that boundary.
`parseEdgeInsets` and `parseFontWeight` are reached through `TomCtr.edgeInsets`
and `TomCtr.textStyle`, which are long-established entry points with call sites
throughout the widget layer; their resource route stays where callers already
find it rather than moving here as an eighteenth `resolve…`. What is not
allowed is the arrangement they replaced — `TomCtr` holding a private copy of
each parser, kept in step by hand. That is why both are public here: something
outside the class resolves them.

Which accessor a resolver reads through follows from its parser's own
signature, and is not a free choice. Twelve parsers take a
`Map<String, dynamic>?`, so their resolvers read `TomCtr.map`. The seven that
take a bare `dynamic` — `parseBorderRadius`, `parseAlignment`, `parseOffset`,
`parseVisualDensity`, `parseScrollPhysics` and the two resolved by `TomCtr`,
the rows below that advertise a scalar or list form — read the raw value
instead, because `TomCtr.map` yields `null` for anything that is not a map and
those forms would otherwise be documented here and unreachable from a resource.
Four of the five with a resolver in this class additionally unwrap a map
carrying the value under the property's own name (`radius`, `alignment`,
`visualDensity`, `physics`), so a resource can group it with siblings;
`resolveOffset` has no such key, `{dx, dy}` being a value form rather than a
wrapper.

[`tom_flutter_ui_forms/test/widget_base/style_resolvers_layering_test.dart`](../../tom_flutter_ui_forms/test/widget_base/style_resolvers_layering_test.dart)
reads the source and holds it to every part of that rule — including the
derived one, so a parser widened to `dynamic` later drags its resolver along —
and so a resolver that opens a second route to the provider, or a parser that
starts reading resources and can no longer be called with a plain map, fails
rather than silently moving the boundary. It also fails if any member name is
declared in both classes, which is what keeps the private-copy arrangement from
coming back.
[`tom_flutter_ui_forms/test/widget_base/style_resolvers_resource_route_test.dart`](../../tom_flutter_ui_forms/test/widget_base/style_resolvers_resource_route_test.dart)
exercises the same five through a real resource tree, asserting that each
scalar or list form yields exactly what the direct `parse…` call does, and
[`tom_flutter_ui_forms/test/widget_base/shared_parsers_test.dart`](../../tom_flutter_ui_forms/test/widget_base/shared_parsers_test.dart)
does the same for the two `TomCtr` resolves.

| Resolver | Parses |
| -------- | ------ |
| `parseTextStyle` / `resolveTextStyle` | `TextStyle` (font, colour, decoration, overflow) |
| `parseButtonStyle` / `resolveButtonStyle` | `ButtonStyle` (colours wrapped in `WidgetStatePropertyAll`, sizes, padding) |
| `parseInputDecoration` / `resolveInputDecoration` | `InputDecoration` (texts, colours, nested styles) |
| `parseMenuStyle` / `resolveMenuStyle` | `MenuStyle` |
| `parseShapeBorder` / `resolveShapeBorder` | `ShapeBorder` (rounded / beveled / stadium / circle / continuous) |
| `parseBorderSide` / `resolveBorderSide` | `BorderSide` |
| `parseBorderRadius` / `resolveBorderRadius` | `BorderRadius` (number / per-corner / `all`) |
| `parseDecoration` / `resolveDecoration` | `BoxDecoration` (colour, border, radius, shadows, shape) |
| `parseBoxConstraints` / `resolveBoxConstraints` | `BoxConstraints` |
| `parseAlignment` / `resolveAlignment` | `AlignmentGeometry` (named or `{x, y}`) |
| `parseOffset` / `resolveOffset` | `Offset` (`{dx, dy}` / `{x, y}` / `[dx, dy]`) |
| `parseTableBorder` / `resolveTableBorder` | `TableBorder` (per-side or `all`) |
| `parseVisualDensity` / `resolveVisualDensity` | `VisualDensity` (named or `{horizontal, vertical}`) |
| `parseIconThemeData` / `resolveIconThemeData` | `IconThemeData` |
| `parseStrutStyle` / `resolveStrutStyle` | `StrutStyle` |
| `parseTextHeightBehavior` / `resolveTextHeightBehavior` | `TextHeightBehavior` |
| `parseScrollPhysics` / `resolveScrollPhysics` | `ScrollPhysics` (bouncing / clamping / never / always / page / fixedExtent) |
| `parseEdgeInsets` / `TomCtr.edgeInsets` | `EdgeInsets` (number / `[…]` / `{all}` / `{horizontal, vertical}` / per-side) |
| `parseFontWeight` / `TomCtr.textStyle` | `FontWeight` (`normal` / `bold` / `w100`…`w900` in any case, or `100`…`900`) |

All parsers skip an entry they cannot use rather than raising, so a
partially-specified resource map yields a partially-populated object rather than
an error. They return `null` in the other case — when the input contributed
*nothing*, whether it was `null`, empty, or held only keys and values no parser
reads. Those are the only two outcomes; none of them has a failure mode.

Skipping is per entry, and for the list forms that means per *element*: what a
parser rejects is the individual value, never the container it arrived in.
`parseEdgeInsets(['x', 2])` still names a vertical inset of 2 and yields one,
and does so identically at every list length it reads. The shape itself is not
negotiable in the same way — a list of a length no form names, such as
`[1, 2, 3]`, is rejected outright, because there is no way to tell which three
sides were meant.

The two rules compose without overlapping, and the list forms are where that is
easiest to see. Skipping protects a *survivor*: it costs the bad element its own
slot so the good ones still arrive. Where no element survived there is nothing
to protect, and the second rule applies instead — `['x']` and `['x', 'y']` are
`null`, not `EdgeInsets.zero`, exactly as `{'all': 'x'}` and `{'nonsense': 1}`
are. Zero insets and no insets are different answers, and only one of them lets
a caller's `?? fallback` run.

`ButtonStyle`'s three size maps are the one place a missing entry is *completed*
rather than skipped, because a `Size` has no partially-populated form — and each
of the three completes differently, so there is no single default that would do:

| Resource | Yields | Why |
| -------- | ------ | --- |
| `minimumSize: {height: 40}` | `Size(0, 40)` | An unspecified minimum is no minimum. |
| `maximumSize: {height: 40}` | `Size(Infinity, 40)` | An unspecified maximum is no maximum. |
| `fixedSize: {height: 40}` | *discarded* | Neither `0` nor `Infinity` is what "fixed" means. |

Naming only the height is the natural thing an author writes — "buttons on this
screen are at least 40 high" says nothing about width — so the completion has to
be the one the slot means. A size map naming *neither* dimension constrains
nothing and is discarded in all three slots, which keeps `minimumSize: {}` from
being the sole reason a `ButtonStyle` comes back non-null.

The distinction matters at the call site, where `parseX(map) ?? fallback` is the
shape the API invites. It only reaches the fallback if a map that contributed
nothing comes back `null`. A default-constructed object would render plausibly
instead — `TextStyle()` inherits from the ambient theme — so a typo'd bundle
would look styled, the fallback would never run, and nothing would report the
mistake. `TomCtr.textStyle` answers the same question the same way for the
resource-tree half of the module.

An unrecognised value for `type` in `parseShapeBorder` or `shape` in
`parseDecoration` counts as contributing nothing, on the same grounds: reading
a misspelled name as the default shape would turn a typo into a real shape.

[`tom_flutter_ui_forms/test/widget_base/widget_base_resolvers_test.dart`](../../tom_flutter_ui_forms/test/widget_base/widget_base_resolvers_test.dart)
asserts the `null` return for all 19 parsers, and holds its own list of them to
the class's member count so a parser added later cannot be exempt in silence.
There is no exempt parser: the list is the whole class, and the property is
asserted the same way for every entry in it.

## Dependencies

| Dependency | Kind | Imported by | For |
| ---------- | ---- | ----------- | --- |
| `dart:async` | dart | `tom_observed_params.dart` | `runZoned` and `Zone`: the collecting zone `TomObservedParams.collect` runs its body in |
| `dart:collection` | dart | `tom_observed_params.dart` | identity sets for the collected observables and the walked maps and lists |
| `flutter` | package | `tom_authorization_scope.dart`, `tom_construction_helpers.dart`, `tom_node_base.dart`, `tom_policy_node_base.dart`, `tom_scope_widgets.dart`, `tom_style_resolvers.dart` | `widgets.dart` and `material.dart` — the base classes every Tom widget extends; `scheduler.dart`, the frame phase a refresh arrives in |
| `tom_core_kernel_base` | package | 10 of 14 files | `TomScope`, `TomAuthorization`, `TomAuthState`, `TomAuthorizable`, `TomAuthorizationGroup`, `TomAuthorizer`, `TomTextResourceProvider` |
| [groups](groups.md) | module | `tom_node_base.dart` | `TomStatelessGroupMemberElement`, which holds a node's group membership while it is mounted |
| [resource_auth](resource_auth.md) | module | `tom_construction_helpers.dart`, `tom_style_resolvers.dart` | `TomUIColors`, `TomUIIcons` |
| [theme](theme.md) | module | `tom_policy_node_base.dart` | `TomThemeScope` |

> Because the barrel pulls in `flutter/material` (→ `dart:ui`), code that
> imports `widget_base` runs under the Flutter toolchain. Two executable
> examples split the module along the same line this page does — resource
> binding on one side, nodes on the other — and both are exercised by
> `flutter test`:
>
> - [`tom_flutter_ui_forms/example/widget_base/widget_base_example.dart`](../../tom_flutter_ui_forms/example/widget_base/widget_base_example.dart)
>   — resource binding: `TomCtr` lookups and `TomStyleResolvers` parsing.
> - [`tom_flutter_ui_forms/example/widget_base/widget_base_nodes_example.dart`](../../tom_flutter_ui_forms/example/widget_base/widget_base_nodes_example.dart)
>   — identity and scope composition, the four-layer authorization gate, and
>   the family a widget belongs to. None of the three needs a widget tree:
>   `basePath` is computed in the constructor, `resolveEffectiveAuth()` takes
>   no `BuildContext`, and the family is a type test, so the example asserts
>   on constructed nodes rather than pumping them.
