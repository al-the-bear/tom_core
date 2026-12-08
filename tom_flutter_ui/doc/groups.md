# Groups Module

`groups/` is the **collective-visibility** layer of `tom_flutter_ui`. A group
controls the authorization of a whole region of related widgets without putting
an id (and an auth rule) on every leaf: tag the widgets with one
`TomAuthorizationGroup`, and the group's resolved state flows into each member
according to the group's mode.

The module is deliberately thin. The group *implementation*
(`TomAuthorizationGroup`) lives in `tom_core_kernel` and reaches consumers
through `kernel_types.dart` together with its `AuthGroupMode`, so importing
`tom_flutter_ui` is enough to name both. What `groups/` itself adds is
the `TomWidgetMixin` that wires the Tom UI concerns (id, group, authorization,
resources) into widgets that extend Flutter widgets directly.

## Table of Contents

- [Overview](#overview)
- [`TomAuthorizationGroup`](#tomauthorizationgroup)
- [Group modes](#group-modes)
- [Introspecting a group](#introspecting-a-group)
- [`TomWidgetMixin`](#tomwidgetmixin)
- [`TomAuthGate`](#tomauthgate)
- [Typed resource resolution](#typed-resource-resolution)
- [Effective authorization](#effective-authorization)
- [Scope-aware paths](#scope-aware-paths)
- [Dependencies](#dependencies)

---

## Overview

| Symbol | Kind | Purpose |
| ------ | ---- | ------- |
| `TomAuthorizationGroup` | class | A group of `TomAuthorizable` members with weak-reference tracking, a mode, and collective auth resolution. Defined in `tom_core_kernel_base` (which `tom_core_kernel` re-exports), re-exported here. |
| `AuthGroupMode` | enum | `controlsAll` / `controlsWidest` / `controlsNarrowest` — how the group's state applies to members. Re-exported alongside the group. |
| `TomWidgetMixin` | mixin | Gives a Flutter-widget subclass the Tom id/group/auth/resource API; implements `TomAuthorizable`. |
| `TomAuthGate` | class | A one-slot widget that resolves an id/group through the mixin and applies the result to its `child`. For wrappers that cannot resolve their own. |
| `TomGroupMemberElement` | mixin | Element mixin that keeps a widget a member of its `tomGroup` exactly while the element is active. |
| `TomStatelessGroupMemberElement` | class | The `StatelessElement` a stateless Tom widget returns from `createElement`. |
| `TomStatefulGroupMemberElement` | class | The `StatefulElement` a stateful Tom widget returns from `createElement`. |
| `TomParentDataGroupMemberElement` | class | The `ParentDataElement` a parent-data Tom widget returns from `createElement`. |

## `TomAuthorizationGroup`

Create a group and pass it to each related widget:

```dart
final shipping = TomAuthorizationGroup('shipping'); // default mode: controlsWidest

final street = TomTextField(tomId: 'street', tomGroup: shipping);
final city   = TomTextField(tomId: 'city',   tomGroup: shipping);
```

A widget is a member of its group **while it is mounted**. A widget instance
is replaced on every rebuild of its parent and is never told when it leaves the
tree, so the registration is held by its element: every Tom widget returns a
`TomGroupMemberElement` from `createElement`, which joins the group on mount,
moves the registration to the new instance on every update and leaves on
deactivate. A widget that has been constructed but not mounted is not a member,
a rebuilt one is counted once, and a removed one is gone at once — so
`memberCount`, `members`, `findMember`, `isUniform` and `mostRestrictive` report
exactly what is in the tree. Fields and actions are not widgets: they are
members from construction until their form or controller is disposed.

The group still holds its members as **weak references**, so it never keeps a
member alive by itself. `register` / `unregister` manage membership by hand,
for a member outside any tree, and `findMember(tomId)` looks one up.

A Tom widget of your own that mixes in `TomWidgetMixin` joins the same way by
returning the member element of its kind — `TomStatelessGroupMemberElement`,
`TomStatefulGroupMemberElement` or `TomParentDataGroupMemberElement`:

```dart
class MyField extends StatelessWidget with TomWidgetMixin {
  // ... tomId, tomGroup ...
  @override
  StatelessElement createElement() => TomStatelessGroupMemberElement(this);
}
```

## Group modes

A group resolves its own `authState` from its canonical path
(`<scopePath>.<groupId>`) and then combines it with each member's state via
`applyMode`, governed by `AuthGroupMode`:

| Mode | Rule | Example (group = `read`) |
| ---- | ---- | ------------------------ |
| `controlsAll` | Group state **replaces** the member's state. | `full` → group state |
| `controlsWidest` | Group state is the **ceiling**; members may be narrower, not wider. | `full` → `read`; `disabled` → `disabled` |
| `controlsNarrowest` | Group state is the **floor**; more-restrictive members are lifted. | `disabled` → `read`; `full` → `full` |

State ordering, most to least restrictive: `none` < `disabled` < `read` <
`full`. `controlsWidest` uses `narrow`, `controlsNarrowest` uses `widen`.

## Introspecting a group

Every inspection helper reports on **visible** membership: a member whose
`effectiveAuthState` is `none` does not exist from the user's perspective, so
it does not exist for inspection either. `members` is the single place that
filter is applied and every other helper is defined in terms of it, so they
cannot disagree about who is in the group. Registration is the deliberate
exception — `register` / `unregister` work on the raw registrations, so a
hidden member is still tracked and can still be removed.

| Helper | Answer for a group with nothing visible |
| ------ | --------------------------------------- |
| `members` | empty |
| `memberCount` | `0` |
| `isEmpty` / `isNotEmpty` | `true` / `false` |
| `findMember(tomId)` | `null` |
| `isUniform` | `true` |
| `mostRestrictive` | `TomAuthState.none` |

`mostRestrictive` returns the tightest effective state among visible members,
and `none` when there are none. That covers both an empty group and one whose
members are all hidden — to the user those are the same thing, and both show
nothing. It does **not** return `full`, even though `full` is where the
narrowing fold starts: that is the fold's identity element, not a state any
member reported. Leaking it would give the most permissive possible answer for
the one case where the group displays nothing, so a section gated on
`mostRestrictive == full` would treat a fully hidden group as fully editable,
and one gated on `mostRestrictive != none` would render an empty header.

`isUniform` keeps the opposite convention on purpose: "all visible members
share one state" is vacuously true of no members, the same rule
`Iterable.every` follows. When the question is really "does this group have
anything to show?", ask `isEmpty` — that is what it is for.

## `TomWidgetMixin`

`TomWidgetMixin` is `on Widget implements TomAuthorizable`. Mix it into a widget
that extends a Flutter original to gain:

- `tomId` / `tomGroup` / `scope` / `authorizer` / `uiStateController` hooks,
- `effectiveScope` (the explicit `scope`, or `TomScope.current`),
- `basePath` (the canonical `<scopePath>.<tomId>` path),
- `getAuth()` / `effectiveAuthState`,
- [typed resource resolution](#typed-resource-resolution) via `TomCtr`,
- visual helpers `checkHidden()` and `applyAuthState(context, child)`,
- `debugLabel`, a `<RuntimeType>(id: w, group: grp)` description that omits
  whichever of the two is absent. It matches `TomNodeBase.debugLabel`, so a
  widget reads the same way whether it mixes this in or extends the base
  class.

## `TomAuthGate`

`TomWidgetMixin` assumes the wrapper has a `build` of its own to resolve in.
Eight wrappers do not, for two structural reasons:

| Reason | Wrappers |
| ------ | -------- |
| The Flutter original is **not a widget** — it is a plain class that *holds* widgets, so `on Widget` cannot apply and there is no `build` | `TomDataCell`, `TomDataColumn`, `TomDataRow`, `TomExpansionPanel` |
| The original's `State` is **private to the framework**, so `super.build(context)` is unreachable and there is nothing to wrap | `TomAnimatedPositioned`, `TomAnimatedPositionedDirectional`, `TomSnackBar`, `TomSnackBarAction` |

Those wrappers put the decision in the slot they own instead. `TomAuthGate`
mixes in `TomWidgetMixin`, so it is the *same* resolver — the four layers, the
group ceiling, the scope and the visual treatments all behave identically to a
widget that gates itself:

```dart
ExpansionPanel(
  headerBuilder: (context, isExpanded) => TomAuthGate(
    tomId: 'panel',
    child: const Text('Basic info'),
  ),
  // One gate joins the group for the panel; the second only gates.
  body: TomAuthGate(tomId: 'panel', joinsGroup: false, child: Text('...')),
);
```

A gate with a `tomGroup` is **a member of it while mounted**, like every other
Tom widget, so the slot it governs is a member that `memberCount`, `findMember`
and the other inspection helpers see. The gate is the member because the
wrapper around it has no element to register from — a plain class has none,
and a private `State` is out of reach. A host that gates two slots under one id
passes `joinsGroup: false` to the second gate, which is what
`TomExpansionPanel` does with its body; the gate still resolves through the
group, it is just not counted twice. Constructing a gate has no side effect, so
its constructor is `const`.

It is a widget rather than a helper function because the `read` and `disabled`
treatments read the ambient `TomTheme`, which only exists once there is a
`BuildContext` — so the decision has to be applied during build, not at
construction.

Two of the eight cannot be hidden by gating a slot alone, and each answers that
differently:

- **`TomDataRow`** has no slot: `DataTable` demands one cell per column from
  every row, so a row that blanked itself would read as missing data rather
  than as a withheld permission. It exposes `authState` / `isVisible` /
  `isReadonly` and expects the caller to filter — `rows.where((r) => r
  is! TomDataRow || r.isVisible)`.
- **`TomSnackBar`** gates its `content`, but an empty bar would still slide up.
  A snack bar is *presented* rather than composed, so the last moment at which
  not-presenting is possible is the presenting call: `TomMessenger` reads
  `effectiveAuthState` and returns `null` instead of showing a bar that
  resolves to `TomAuthState.none`.

All eight wrappers accept `authorizer` and `uiStateController` beside
`tomId`/`tomGroup`/`scope` and hand all five to the gate, so the layer count
does not depend on which kind of wrapper you happen to be holding:

```dart
TomDataCell(
  tomId: 'salary',
  authorizer: TomAuthorizer(resolve: (_) => TomAuthState.disabled),
  child: Text(employee.salary),
);
```

Both extra layers narrow only: an `authorizer` answering `full` under a `none`
resource rule leaves the slot hidden, and a `uiStateController` can never
widen what the layers before it decided.

`TomAuthGate.resolve(...)` takes the same five inputs and answers the question
without building anything — it calls the shared four-layer resolver directly
with the path and scope a gate would derive, so it joins no group — it is what `TomDataCell.authState`,
`TomDataRow.authState` and `TomDataColumn.authState` call, including from
`TomDataCell.empty`, which renders nothing but still reports.

A gate with all four of `tomId`, `tomGroup`, `authorizer` and
`uiStateController` unset returns its `child` untouched: nothing to look up
and nobody to ask means nothing to narrow. Any one of them being present is
enough to make the gate resolve.

## Typed resource resolution

The mixin offers one resource helper, `getText(suffix)`. Typed values are
resolved through the `TomCtr` statics with the widget's `basePath` — the one
resolution surface every widget in the kit uses. Each resolves
`<basePath>.<suffix>`, so it follows the widget's scope exactly as `basePath`
does. They differ in what they do when the resource is **not** there, and that
difference is the thing to know before picking one:

| Call | Returns | If the resource is absent |
| ---- | ------- | ------------------------- |
| `getText(suffix)` | `String` | the resolved key itself, e.g. `'w.label'` — or `''` when the widget has no `tomId` |
| `TomCtr.color(basePath, suffix)` | `Color?` | `null` |
| `TomCtr.doubleVal(basePath, suffix)` | `double?` | `null` |
| `TomCtr.intVal(basePath, suffix)` | `int?` | `null` |
| `TomCtr.boolVal(basePath, suffix)` | `bool?` | `null` |
| `TomCtr.edgeInsets(basePath, suffix)` | `EdgeInsets?` | `null` |
| `TomCtr.doubleOrFail(basePath, suffix)` | `double` | **throws `StateError`** |

`doubleOrFail` is the only lookup here that can bring a build down, so it is
for values a widget genuinely cannot render without — a size it has no default
for. It throws for three separate reasons, each with its own message: the
widget has no `tomId` (so there is no key to look up), no resource exists at
the key, or the value exists but is not numeric. The nullable lookups answer
`null` to all three, including the unparseable case.

```dart
// tomId: 'w', with no resource installed
TomCtr.doubleVal(widget.basePath, 'size');     // null
TomCtr.doubleOrFail(widget.basePath, 'size');  // StateError: Tom widget requires
                                               // either an explicit size or a
                                               // numeric resource value at w.size.
```

`getText` is the member whose behaviour the name does *not* announce. It
neither returns `null` nor throws — a miss yields the key back, so an
unresourced label renders as `w.label` on screen instead of silently
disappearing. That is deliberate (it makes a missing translation obvious during
development), but it means `getText` never signals absence in-band; use
`TomCtr.exists` if you need to branch on it.

## Effective authorization

`getAuth()` composes the resolution layers in order:

1. **Resource auth** for `basePath` (via `TomAuthorization.resolveAuth`).
2. **Group** (`tomGroup.applyMode`).
3. **Per-widget authorizer** (`authorizer.effectiveAuth`).
4. **Build-time UI state controller** (`uiStateController.apply`, narrows only).

So a field whose resource auth is `full` but whose group resolves to `read`
under `controlsWidest` ends up `read`. The model needs no `BuildContext` — only
the visual `applyAuthState` does (it returns `SizedBox.shrink()` for `none`, a
dimmed `AbsorbPointer` for `disabled`, the read-only style for `read`, and the
child unchanged for `full`).

## Scope-aware paths

Both the member and the group path are prefixed by the scope, so the same
`tomId`/`groupId` resolves to different rules per context. A scope reaches a
widget in one of two ways, and both prefix both paths.

**Ambient** — the widget is constructed inside the scope's zone, and reads it
from there:

```dart
TomScope.withScope('checkout', () {
  final field = TomTextField(tomId: 'street', tomGroup: shipping);
  field.basePath;              // 'checkout.street'
  shipping.resolveGroupPath(); // 'checkout.shipping'
});
```

**Explicit** — the scope is handed over as a value. This is what the `scope`
constructor parameter is for, and it is the case
[`ScopeCapture`](../lib/src/widget_base/tom_scope_widgets.dart) exists to
serve: Flutter invokes a builder callback from its own zone, long after the
constructing one has been left, so `TomScope.current` there is the *wrong*
answer and the scope has to travel as an argument instead.

```dart
final checkout = TomScopeBase(scopeId: 'checkout');

// Constructed outside any zone — the scope arrives as an argument.
final field = TomTextField(
  tomId: 'street',
  tomGroup: shipping,
  scope: checkout,
);

field.basePath;                      // 'checkout.street'
shipping.resolveGroupPath(checkout); // 'checkout.shipping'
```

The two forms are interchangeable: `getAuth()` resolves the member and the
group in one frame — `effectiveScope`, which is the explicit `scope` when there
is one and `TomScope.current` otherwise — so the same widget, group and rules
produce the same answer either way.

That single frame is the whole point. The member path and the group path are a
`<prefix>.<id>` pair; if the prefix differed between them, the group would be
looked up at a path that belongs to nobody — or, worse, to a *different*
group of the same name in another scope, whose rule then silently replaces the
ceiling this member was supposed to be under.

`resolveGroupPath()` and `applyMode(state)` both take the scope as an optional
argument and fall back to `TomScope.current`, so a caller standing in the frame
it is asking about passes nothing.

Every kind of member names its frame the same way, and none of them relies on
that fallback: a widget uses `effectiveScope`, a `TomAction` its
`constructionScope` (its own `scope` or the controller's), and a `TomField` its
`constructionScope` (its form's, or the ambient scope when it has no form).
Each is captured when the member is built, because a member is a long-lived
object and only the zone it was built in describes where it actually lives —
reading the ambient zone per lookup would make the ceiling depend on where the
*reader* stands.

For an action and a form field the frame is the controller's or the form's, one
segment shallower than the member's own path: the controller id and the form id
are the member's **namespace** within the frame, not its location. That is what
lets one group hold a form's field and that same form's action and mean one
ceiling for both.

## Dependencies

| Dependency | Kind | Imported by | For |
| ---------- | ---- | ----------- | --- |
| `flutter` | package | `tom_auth_gate.dart`, `tom_group_membership.dart`, `tom_widget_mixin.dart` | `package:flutter/widgets.dart`, and `ParentData` from `rendering.dart` |
| `tom_core_kernel_base` | package | `tom_auth_gate.dart`, `tom_group_membership.dart`, `tom_widget_mixin.dart` | `TomAuthorizationGroup`, `AuthGroupMode`, `TomAuthState`, `TomAuthorization`, `TomAuthorizer`, `TomScope`, `TomCtr` |
| [theme](theme.md) | module | `tom_widget_mixin.dart` | the read-only style for the `read` treatment |
| [widget_base](widget_base.md) | module | `tom_auth_gate.dart`, `tom_widget_mixin.dart` | `TomAuthLayers`, `TomCtr`, `TomScopePath`, `TomWidgetSurface` |

> The group and mixin resolution logic is pure and needs no widget tree (only
> `applyAuthState` does), but the package barrel pulls in `flutter/material`
> (→ `dart:ui`), so run the example under the Flutter toolchain — see
> [`tom_flutter_ui_forms/example/groups/groups_example.dart`](../../tom_flutter_ui_forms/example/groups/groups_example.dart),
> exercised by `flutter test`.
