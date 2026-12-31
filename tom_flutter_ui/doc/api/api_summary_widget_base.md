# Tom Flutter UI API Reference: Widget Base Module

The foundation every Tom widget stands on: the node chain that carries identity
and authorization, the family bases, and the two static resolvers that turn
resource entries into Flutter values.

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [The surface contract](#the-surface-contract)
  - [TomWidgetSurface](#tomwidgetsurface)
- [The node chain](#the-node-chain)
  - [TomNodeBase](#tomnodebase)
  - [TomPolicyNodeBase](#tompolicynodebase)
  - [TomFamilyBase](#tomfamilybase)
  - [TomButtonBase](#tombuttonbase)
  - [TomInputBase](#tominputbase)
  - [TomSelectBase](#tomselectbase)
  - [TomToggleBase](#tomtogglebase)
  - [TomSliderBase](#tomsliderbase)
  - [TomContainerBase](#tomcontainerbase)
  - [TomDialogBase](#tomdialogbase)
  - [TomTableBase](#tomtablebase)
  - [TomLabelBase](#tomlabelbase)
  - [TomImageBase](#tomimagebase)
  - [TomNavigationBase](#tomnavigationbase)
  - [TomProgressBase](#tomprogressbase)
  - [TomChipBase](#tomchipbase)
  - [TomListBase](#tomlistbase)
  - [TomTreeBase](#tomtreebase)
  - [TomSliverBase](#tomsliverbase)
  - [TomAnimatedBase](#tomanimatedbase)
  - [TomEffectBase](#tomeffectbase)
  - [TomInteractionBase](#tominteractionbase)
  - [TomBuilderBase](#tombuilderbase)
- [Scope-capturing bases](#scope-capturing-bases)
  - [TomStatelessWidget](#tomstatelesswidget)
  - [TomStatefulWidget](#tomstatefulwidget)
  - [TomState](#tomstate)
- [Screen elements](#screen-elements)
  - [TomScreenElementsProvider](#tomscreenelementsprovider)
  - [TomScreenElementsProviderBase](#tomscreenelementsproviderbase)
- [Authorization](#authorization)
  - [TomAuthLayers](#tomauthlayers)
  - [TomAuthorizationScope](#tomauthorizationscope)
  - [TomObservedParams](#tomobservedparams)
- [Path composition](#path-composition)
  - [TomScopePath](#tomscopepath)
- [Resource resolution](#resource-resolution)
  - [TomCtr](#tomctr)
- [Style resolution](#style-resolution)
  - [TomStyleResolvers](#tomstyleresolvers)
- [Text keys of the wrappers](#text-keys-of-the-wrappers)
  - [TomTextKey](#tomtextkey)
  - [TomTextKeyKind](#tomtextkeykind)
  - [TomTextKeyPresence](#tomtextkeypresence)
- [Global Functions and Constants](#global-functions-and-constants)

## Overview

Sources: `lib/src/widget_base/tom_auth_layers.dart`, `lib/src/widget_base/tom_authorization_scope.dart`, `lib/src/widget_base/tom_construction_helpers.dart`, `lib/src/widget_base/tom_family_base.dart`, `lib/src/widget_base/tom_node_base.dart`, `lib/src/widget_base/tom_observed_params.dart`, `lib/src/widget_base/tom_policy_node_base.dart`, `lib/src/widget_base/tom_scope_path.dart`, `lib/src/widget_base/tom_scope_widgets.dart`, `lib/src/widget_base/tom_screen_elements_provider.dart`, `lib/src/widget_base/tom_style_resolvers.dart`, `lib/src/widget_base/tom_widget_surface.dart`, `lib/src/widget_base/tom_wrapper_text_keys.dart`, `lib/src/widget_base/widget_base.dart`.

The module `lib/src/widget_base/` is barrelled by `widget_base.dart`.

A Tom widget is a Flutter widget plus exactly four things: an identity
(`tomId`), an optional group membership, a resource path derived from the
active scope, and an authorization state that can hide, disable or read-only
the widget before it ever builds. This module supplies all four, so neither the
widget kit nor the form system re-implements identity, resource lookup or the
authorization gate.

Thirty-five exported types and sixty-five public statics. The bulk of both is
two static classes — `TomCtr` (23 statics) and `TomStyleResolvers` (36) — plus
the twenty family branch bases, each of which is a widget family.

`TomAuthorizable` is named throughout and is **not** declared here: it is the
kernel's, reaching this package through `lib/src/kernel_types.dart`.
`TomWidgetSurface` implements it and adds the fourth member.

Headings carry the bare type name; generic parameters appear in the body.

## Class Hierarchy

```text
TomAuthorizable (tom_core_kernel)
└── TomWidgetSurface
    └── TomNodeBase (StatelessWidget)
        └── TomPolicyNodeBase
            └── TomFamilyBase
                └── 20 branch bases (TomButtonBase, TomInputBase, …)

StatelessWidget → TomStatelessWidget
StatefulWidget  → TomStatefulWidget → TomState<T>
StatefulWidget  → TomAuthorizationScope

TomScreenElementsProvider → TomScreenElementsProviderBase

TomAuthLayers     — one static
TomObservedParams — two statics
TomScopePath      — three statics
TomCtr            — 23 statics
TomStyleResolvers — 36 statics
```

## The surface contract

### TomWidgetSurface

`abstract interface class TomWidgetSurface implements TomAuthorizable`. The
kernel's `TomAuthorizable` carries three of the four members a Tom widget adds —
`tomId`, `tomGroup`, `effectiveAuthState`; this adds the fourth, `String? get
basePath`, the resolved resource path. Naming one contract for both routes to a
Tom widget — the node chain and `TomWidgetMixin` in `groups/` — is what lets the
conformance suite treat them uniformly. It also names `Map<String, Object?>? get params`: the parameters every text and semantics key the widget reads is rendered with (`${name}` in the kernel's text language; a value may be a function without arguments, called when a text reads it). An explicit text argument is shown as given.

## The node chain

Every Tom widget in `widgets/` extends one of the twenty branch bases, so it
passes through all three classes below. That is why authorization cannot be
forgotten: it is not a mixin a wrapper opts into, it is a link in the chain.

### TomNodeBase

`abstract class TomNodeBase extends StatelessWidget implements TomWidgetSurface`.
Holds `tomId`, `tomGroup`, `scope`, `authorizer`, `uiStateController`, the
`constructionScope` captured at construction, and the resolved `basePath`. The
constructor captures `TomScope.current` if no `scope` is given, which is what
makes a widget built inside a scope resolve against it even when it is rendered
elsewhere. It also holds `params`, the parameters its texts from resources are rendered with, which every wrapper forwards (`super.params`).

#### Properties and Methods — further members

| Member | Declaration | Description |
| --- | --- | --- |
| `debugLabel` | `String get debugLabel` | Debug description for this node. |

#### Properties and Methods — further members

| Member | Declaration | Description |
| --- | --- | --- |
| `createElement` | `StatelessElement createElement()` | Joins [tomGroup] while mounted rather than on construction, so the group counts the node in the tree and not every instance a rebuild produced. |

### TomPolicyNodeBase

`abstract class TomPolicyNodeBase extends TomNodeBase`. Adds the gate: `build`
resolves `effectiveAuthState` through `resolveEffectiveAuth()` and routes to one
of three hooks a subclass may override — `buildContent` (abstract, the normal
rendering), `buildReadonly` and `buildDisabled` (defaulting to the nearest
`TomThemeScope`'s `readonlyStyle` / `disabledStyle`). `TomAuthState.none`
renders `SizedBox.shrink()` and never calls a hook. Every visible state is
announced to a screen reader around the hook's widget — a semantics node named
by `basePath`, read-only in `read`, not enabled in `disabled`
(`TomStateStyle.announce`). `buildsSliver` (`false` here) says the content is a
sliver: the node is then a `SliverSemantics`, the treatments their sliver forms
and `none` an empty sliver.

### TomFamilyBase

`abstract class TomFamilyBase extends TomPolicyNodeBase`. The common supertype
of the twenty branch bases below; it declares no members of its own. A widget's
family is the branch base it extends, asked with a type test
(`widget is TomButtonBase`). No branch base extends another, so a widget
belongs to exactly one family.

### TomButtonBase

`abstract class TomButtonBase extends TomFamilyBase`. The button family.

### TomInputBase

`abstract class TomInputBase extends TomFamilyBase`. The input family — single-line text inputs.

### TomSelectBase

`abstract class TomSelectBase extends TomFamilyBase`. The select family — dropdowns, popup menus.

### TomToggleBase

`abstract class TomToggleBase extends TomFamilyBase`. The toggle family — switches, checkboxes, radios.

### TomSliderBase

`abstract class TomSliderBase extends TomFamilyBase`. The slider family.

### TomContainerBase

`abstract class TomContainerBase extends TomFamilyBase`. The container family — structural wrapper widgets.

### TomDialogBase

`abstract class TomDialogBase extends TomFamilyBase`. The dialog family.

### TomTableBase

`abstract class TomTableBase extends TomFamilyBase`. The table family — data tables, paginated tables.

### TomLabelBase

`abstract class TomLabelBase extends TomFamilyBase`. The label family — text, rich text, selectable text.

### TomImageBase

`abstract class TomImageBase extends TomFamilyBase`. The image family — icons, avatars, images.

### TomNavigationBase

`abstract class TomNavigationBase extends TomFamilyBase`. The navigation family — tab bars, drawers, rails.

### TomProgressBase

`abstract class TomProgressBase extends TomFamilyBase`. The progress family — indicators, spinners.

### TomChipBase

`abstract class TomChipBase extends TomFamilyBase`. The chip family — filter, choice, action chips.

### TomListBase

`abstract class TomListBase extends TomFamilyBase`. The list family — list views, list tiles.

### TomTreeBase

`abstract class TomTreeBase extends TomFamilyBase`. The tree family — tree views.

### TomSliverBase

`abstract class TomSliverBase extends TomFamilyBase`. The sliver family — sliver-based scrolling widgets. `buildsSliver` answers `true`, so its members are announced and treated as slivers.

### TomAnimatedBase

`abstract class TomAnimatedBase extends TomFamilyBase`. The animated family — implicit animations.

### TomEffectBase

`abstract class TomEffectBase extends TomFamilyBase`. The effect family — visual effects, filters, backdrops.

### TomInteractionBase

`abstract class TomInteractionBase extends TomFamilyBase`. The interaction family — gesture detectors, drag targets.

### TomBuilderBase

`abstract class TomBuilderBase extends TomFamilyBase`. The builder family — stream, future, value-listenable builders.

## Scope-capturing bases

For a widget that is **not** a Tom wrapper but still has to resolve resources
against the scope it was built in. They capture `TomScope.current` in the
constructor and restore it around `buildContent`, which is the whole of what
they do — there is no `tomId` and no authorization.

### TomStatelessWidget

`abstract class TomStatelessWidget extends StatelessWidget`. Implement
`buildContent(BuildContext)`, not `build`.

### TomStatefulWidget

`abstract class TomStatefulWidget extends StatefulWidget`, exposing the
captured `constructionScope` to its state.

### TomState

`abstract class TomState<T extends TomStatefulWidget> extends State<T>`. The
state half of the pair: implement `buildContent(BuildContext)`.

#### Properties and Methods — further members

| Member | Declaration | Description |
| --- | --- | --- |
| `build` | `Widget build(BuildContext context)` | |

## Screen elements

### TomScreenElementsProvider

`abstract interface class TomScreenElementsProvider`. The contract a screen
satisfies to declare its widgets as typed fields that reflection can discover:
one member, `TomScope get scope`.

### TomScreenElementsProviderBase

The concrete base, which is also a `TomScope`. Its constructor takes an
optional pass-through scope; `scope` answers that scope when one was given and
`this` otherwise, so a provider is either its own scope or transparent to an
enclosing one. `getScopePath()` is the resulting path.

#### Properties and Methods — further members

| Member | Declaration | Description |
| --- | --- | --- |
| `runInScope` | `T runInScope<T>(T Function() body)` | |

## Authorization

### TomAuthLayers

One static, and the reason the class exists: `TomAuthLayers.resolve` is the
single place the layer order lives.

```dart
static TomAuthState resolve({
  required String? basePath,
  required TomAuthorizationGroup? group,
  required TomScope groupScope,
  required TomAuthorizer? authorizer,
  required TomUIStateController? uiStateController,
  TomAuthState? narrowBy,
})
```

Three callers share it — `TomPolicyNodeBase.resolveEffectiveAuth`,
`TomWidgetMixin.getAuth` and `TomField.resolveEffectiveAuth` — and only the
last supplies `narrowBy`. `groupScope` is passed rather than derived so the
group's rule and the widget's `basePath` are looked up in the same scope.

### TomAuthorizationScope

Rebuilds its subtree on every `TomAuthorization.refresh()` (a sign-in or
sign-out, new roles, a reloaded policy, another adapter installed), so every
widget that reads its grade while building asks again. Placed once near the
root.

```dart
const TomAuthorizationScope({Key? key, required Widget child})
static int revisionOf(BuildContext context)
```

| Member | Description |
| --- | --- |
| `child` | The subtree whose grades follow the authorization. |
| `revisionOf` | The `TomAuthorization.revision` the nearest scope built with, registering `context` to rebuild when it changes; without a scope, `TomAuthorization.revision`. For a widget that keeps something derived from a grade outside its build. |

Every element below the scope is marked to rebuild, as a hot reload does: a
widget that reads a grade in `build` registers with nothing narrower. A refresh
that fires during a build is applied after the frame.

### TomObservedParams

Two statics: how `TomObserving` learns which observables its builder's widgets
show.

```dart
static void report(Map<String, Object?>? params)
static (T, Set<TomObservable>) collect<T>(T Function() body)
```

| Static | Description |
| --- | --- |
| `report` | Called by every Tom widget constructor that takes `params`; hands them to the collector of the current zone, and does nothing outside `collect`. |
| `collect` | Runs `body` in a collecting zone and answers its result with the observables reported meanwhile, by identity, in the order first reported: a `TomObservable` at the top level or inside a plain map or list (recursively); a `TomClass`, `TomList` or `TomMap` as a whole; not a function value. |

## Path composition

### TomScopePath

The one place a scope path and a widget id become a canonical resource path.

| Static | Signature | Returns |
| --- | --- | --- |
| `join` | `String join(String parentPath, String tomId)` | `parentPath.tomId` (the id alone when `parentPath` is empty); forwards to the kernel's `TomScope.joinPath` |
| `qualify` | `String qualify(String tomId, [TomScope? scope])` | the id qualified by `scope` or the ambient one |
| `resolve` | `String? resolve(String? tomId, [TomScope? scope])` | the same, `null` when `tomId` is `null` |

`qualify` and `resolve` differ only in nullability, which is what lets a widget
with no id skip the lookup instead of composing a path ending in `null`.

## Resource resolution

### TomCtr

Twenty-three statics, each taking a `basePath` and an optional `suffix`. Three
shapes say what a *miss* means, so the caller chooses rather than the resolver:
the plain reader answers the key back (a missing label renders as its own path,
which is how you spot one on screen), `…OrNull` answers `null`, and `…OrFail`
throws a `StateError`.
The three text readers render the text in the kernel's text language
(`TomTextTemplate`), with the text's key and `params` (`${name}`).

| Static | Signature |
| --- | --- |
| `resolvePath` | `String? resolvePath(String? tomId, [TomScope? scope])` |
| `childTomId` | `String? childTomId(String? tomId, String suffix)` |
| `text` | `String text(String? basePath, [String suffix = '', Map<String, Object?>? params])` |
| `textOrNull` | `String? textOrNull(String? basePath, [String suffix = '', Map<String, Object?>? params])` |
| `textOrFail` | `String textOrFail(String? basePath, String suffix, {Widget? supersededBy, Map<String, Object?>? params})` |
| `exists` | `bool exists(String? basePath, [String suffix = ''])` |
| `color` | `Color? color(String? basePath, [String suffix = ''])` |
| `colorOrFail` | `Color colorOrFail(String? basePath, String suffix)` |
| `icon` | `IconData? icon(String? basePath, [String suffix = ''])` |
| `iconOrFail` | `IconData iconOrFail(String? basePath, String suffix)` |
| `doubleVal` | `double? doubleVal(String? basePath, [String suffix = ''])` |
| `doubleOrFail` | `double doubleOrFail(String? basePath, String suffix)` |
| `intVal` | `int? intVal(String? basePath, [String suffix = ''])` |
| `intOrFail` | `int intOrFail(String? basePath, String suffix)` |
| `boolVal` | `bool? boolVal(String? basePath, [String suffix = ''])` |
| `value` | `dynamic value(String? basePath, [String suffix = ''])` |
| `list` | `List<dynamic>? list(String? basePath, [String suffix = ''])` |
| `map` | `Map<String, dynamic>? map(String? basePath, [String suffix = ''])` |
| `edgeInsets` | `EdgeInsets? edgeInsets(String? basePath, [String suffix = ''])` |
| `textStyle` | `TextStyle? textStyle(String? basePath, [String suffix = ''])` |
| `inputBorder` | `InputBorder? inputBorder(String? basePath, [String suffix = ''])` |
| `widgetStateColor` | `WidgetStateProperty<Color>? widgetStateColor(String? basePath, [String suffix = ''])` |
| `breakpointed` | `(T? value, List<(double, T)> overrides)? breakpointed<T>(String? basePath, [String suffix = ''])` |

`text` is the only reader with no `…OrNull`: its miss behaviour *is* the
fallback, so a nullable twin would answer a question nobody asks. `colorOrFail`
and `iconOrFail` throw on three distinct failures — no `tomId`, no resource,
and a resource that is present but unusable — because each is a wiring mistake
rather than a missing translation.

`breakpointed<T>` is the one reader that returns a pair: a base value and the
`(width, value)` overrides above it, which is what a responsive property is
stored as.

#### Properties and Methods — further members

| Member | Declaration | Description |
| --- | --- | --- |
| `static` | `static` | Resolves a breakpointed `(value, overrides)` pair from resources. |

## Style resolution

### TomStyleResolvers

Thirty-six statics in `parse…` / `resolve…` pairs. `parse…` takes a map the
caller already holds; `resolve…` takes a resource path, reads the map through
`TomCtr.map`, and parses it. Every `resolve…` returns the same nullable type as
its `parse…` twin and answers `null` when the path holds nothing — or is
itself `null`, which it is for a widget with no `tomId`, so a caller passes a
widget's `basePath` straight through, as it does to `TomCtr`.

| Pair | Produces |
| --- | --- |
| `parseTextStyle` / `resolveTextStyle` | `TextStyle?` |
| `parseButtonStyle` / `resolveButtonStyle` | `ButtonStyle?` |
| `parseInputDecoration` / `resolveInputDecoration` | `InputDecoration?` |
| `parseMenuStyle` / `resolveMenuStyle` | `MenuStyle?` |
| `parseShapeBorder` / `resolveShapeBorder` | `ShapeBorder?` |
| `parseBorderSide` / `resolveBorderSide` | `BorderSide?` |
| `parseBorderRadius` / `resolveBorderRadius` | `BorderRadius?` |
| `parseDecoration` / `resolveDecoration` | `Decoration?` |
| `parseBoxConstraints` / `resolveBoxConstraints` | `BoxConstraints?` |
| `parseAlignment` / `resolveAlignment` | `AlignmentGeometry?` |
| `parseOffset` / `resolveOffset` | `Offset?` |
| `parseTableBorder` / `resolveTableBorder` | `TableBorder?` |
| `parseVisualDensity` / `resolveVisualDensity` | `VisualDensity?` |
| `parseIconThemeData` / `resolveIconThemeData` | `IconThemeData?` |
| `parseStrutStyle` / `resolveStrutStyle` | `StrutStyle?` |
| `parseTextHeightBehavior` / `resolveTextHeightBehavior` | `TextHeightBehavior?` |
| `parseScrollPhysics` / `resolveScrollPhysics` | `ScrollPhysics?` |

Two parsers have no `resolve…` twin, because nothing addresses them by their
own resource path — each is read as part of a larger map: `parseEdgeInsets`
(reached through `TomCtr.edgeInsets`) and `parseFontWeight` (reached through
`parseTextStyle`).

## Text keys of the wrappers

The text keys every widget wrapper reads under its resource path, as data, so a
tool that checks a resource file reads them instead of the constructors.
`test/widgets/wrapper_text_keys_test.dart` builds every wrapper with a provider
that records each key asked for and holds the map to it.

### TomTextKey

`class TomTextKey`. One key of a wrapper: `suffix` (after the wrapper's resource
path: `label`, or `child.label` for the text a wrapper puts into a slot of its
own), `kind` (a `TomTextKeyKind`) and `presence` (a `TomTextKeyPresence`).
Value equality.

### TomTextKeyKind

`enum TomTextKeyKind { text, semantics, setting }`: a text shown to the user, a
text read by assistive technology only, or a value read through the text
resources and never shown (a restoration id, a curve name). The first two are
translated, the third is not.

### TomTextKeyPresence

`enum TomTextKeyPresence { required, optional }`. A `required` key is read
whenever the wrapper has a `tomId` and nothing explicit was given, and a missing
resource shows the dotted key on screen; a widget passed for the same slot takes
its place. An `optional` key is used only when the resource exists.

## Global Functions and Constants

`tomWrapperTextKeys` — `const Map<String, List<TomTextKey>>`: the text keys of
every widget wrapper, by class name. Every wrapper is listed, an empty list
meaning it reads no text; `TomDataColumn` is listed too.

`tomComponentTextKeys` — `const Map<String, List<TomTextKey>>`: the text keys
of the components that read texts under a path of their own but are no widget
wrapper: `TomEmptyState` (`title` required, `description`, `actionLabel`) and
`TomAction` (`label`, `tooltip`, and `icon`, a setting).

`tomWrapperTextKeysBySuffix` — `const Map<String, Map<String, List<TomTextKey>>>`:
per wrapper, the key lists it reads instead when the last segment of its
`tomId` ends in an element suffix: `TomTextField` and `TomTextFormField` as a
`SearchField` read their hint (required) and no label.

| Name | Declaration | Description |
| --- | --- | --- |
| `tomWrapperTextKeysFor` | `List<TomTextKey>? tomWrapperTextKeysFor(String wrapper, {String? tomId})` | The keys [wrapper] reads when built with [tomId]: the variant of `tomWrapperTextKeysBySuffix` whose suffix ends the id's last segment, else `tomWrapperTextKeys[wrapper]`; null for a wrapper the catalogue does not know. |
