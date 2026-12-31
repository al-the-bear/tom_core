# Widgets Module

`widgets/` is the **general widget kit** of `tom_flutter_ui`: 300 Tom types,
291 of them thin wrappers over the Flutter and Cupertino widget set. Each
wrapper adds the Tom concerns — a `tomId`, scope-resolved `basePath`,
authorization, group membership, and resource-driven display values — on top of
the Flutter widget it delegates to, while keeping the familiar Flutter
constructor shape.

> **Looking for a signature?** There is no `doc/api/` summary for this module
> and it is not owed one — see
> [`doc/api/api_summary_index.md`](api/api_summary_index.md) for the rule. A
> wrapper's constructor is its Flutter original's parameters plus the shared
> Tom set, and both halves are machine-held rather than written out: the shared
> set is derived from the base by
> `test/widget_base/base_parameter_claims_test.dart`, and every one of the 299
> types is *constructed* by `test/widgets/widget_conformance_registry.dart`, so
> a constructor that changes shape fails to compile.

The kit spans **20 sub-folders**, one per widget family, behind the
`widgets.dart` barrel. 273 of the 291 wrappers extend their family base class
(`TomButtonBase`, `TomLabelBase`, …) from `widget_base/`; the other 17 mix in
`TomWidgetMixin` because their Flutter original must stay a specific subtype
(see [Family catalogue](#family-catalogue)). Both routes give the same `tomId`,
`basePath` and authorization contract — only family membership is exclusive to
the base classes. See [`doc/widget_base.md`](widget_base.md) for the node hierarchy
and the four-state authorization gate that underpins it.

The remaining nine types are *not* widgets: seven are plain classes that hold
widgets (a data cell, a tree node, …) and are documented beside the widget that
takes them, and two — a page route and a static messenger facade — are
catalogued under [Navigation and messaging](#navigation-and-messaging), below
the family table.

## Table of Contents

- [Overview](#overview)
- [The shared family contract](#the-shared-family-contract)
- [Family catalogue](#family-catalogue)
- [Navigation and messaging](#navigation-and-messaging)
- [Resource-driven construction](#resource-driven-construction)
- [Text keys per wrapper](#text-keys-per-wrapper)
- [Authorization, groups, and scope](#authorization-groups-and-scope)
- [Dependencies](#dependencies)

---

## Overview

| Concern | Where it comes from | Pure-logic? |
| --- | --- | --- |
| Widget family (`widget is TomButtonBase`, …) | the family base the widget extends (one per family, all `TomFamilyBase`) | yes |
| `tomId` → `basePath` (scope-prefixed) | `TomNodeBase` | yes |
| `effectiveAuthState` (resource + authorizer + UI-state + group) | `TomPolicyNodeBase` | yes |
| Resource-resolved display values | `TomCtr` (construction-time) | yes (no `BuildContext`) |
| Rendering (`buildContent` / readonly / disabled treatments) | each wrapper | no (needs a tree) |

## The shared family contract

273 of the kit's 291 widgets are `TomFamilyBase` subclasses, and each belongs
to the family whose base it extends. The family is asked with a type test:

```dart
final button = TomElevatedButton(tomId: 'save', onPressed: save, child: TomText(text: 'Save'));
button is TomButtonBase; // true — the button family
button is TomLabelBase;  // false
button is TomFamilyBase; // true — it belongs to a family
```

No family base extends another, so a widget belongs to exactly one family.
There is no family value to read — the type hierarchy is the classification —
and no widget tree is required.

Through `TomNodeBase` the widget also exposes a `tomId` and a `basePath`
(`<scopePath>.<tomId>`, computed at construction time), and through
`TomPolicyNodeBase` an `effectiveAuthState`. Both resolve without a
`BuildContext`, which is what makes the kit's Tom behaviour unit-testable
without `testWidgets`.

The 17 wrappers that mix in `TomWidgetMixin` instead expose the same `tomId`,
`basePath` and `effectiveAuthState` — the mixin declares them — but belong to
no family. Code that must handle any wrapper should therefore test for
`TomFamilyBase` rather than assume it; the counts here are pinned by
`test/widgets/widget_family_claims_test.dart`, which reads them out of the
sources so this paragraph cannot drift from them.

## Family catalogue

| Family | Base | Representative widgets |
| --- | --- | --- |
| `button` | `TomButtonBase` | `TomElevatedButton`, `TomTextButton`, `TomOutlinedButton`, `TomFilledButton`, `TomIconButton`, `TomFloatingActionButton`, `TomSegmentedButton`, `TomMenuBar` |
| `input` | `TomInputBase` | `TomTextField`, `TomTextFormField`, `TomSearchBar`, `TomAutocomplete`, `TomSearchAnchor`, `TomCupertinoTextField` |
| `select` | `TomSelectBase` | `TomDropdownButton`, `TomPopupMenuButton`, `TomDropdownMenu`, `TomMenuAnchor`, `TomCupertinoPicker` |
| `toggle` | `TomToggleBase` | `TomSwitch`, `TomCheckbox`, `TomRadio`, `TomSwitchListTile`, `TomCheckboxListTile`, `TomToggleButtons` |
| `slider` | `TomSliderBase` | `TomSlider`, `TomRangeSlider`, `TomCupertinoSlider` |
| `container` | `TomContainerBase` | `TomCard`, `TomScaffold`, `TomAppBar`, `TomContainer`, `TomColumn`, `TomRow`, `TomStack`, `TomExpansionTile` |
| `dialog` | `TomDialogBase` | `TomAlertDialog`, `TomSimpleDialog`, `TomBottomSheet`, `TomTooltip`, `TomCupertinoAlertDialog`, `TomDatePickerDialog` |
| `table` | `TomTableBase` | `TomDataTable`, `TomPaginatedDataTable`, `TomTable`, `TomGridView`, `TomReorderableListView` |
| `label` | `TomLabelBase` | `TomText`, `TomSelectableText`, `TomRichText`, `TomBadge`, `TomListTile`, `TomChip` |
| `image` | `TomImageBase` | `TomIcon`, `TomImage`, `TomCircleAvatar`, `TomFadeInImage`, `TomNetworkImage`, `TomAssetImage` |
| `navigation` | `TomNavigationBase` | `TomNavigationRail`, `TomNavigationBar`, `TomTabBar`, `TomDrawer`, `TomStepper`, `TomPageView` |
| `progress` | `TomProgressBase` | `TomCircularProgressIndicator`, `TomLinearProgressIndicator`, `TomRefreshIndicator`, `TomCupertinoActivityIndicator` |
| `chip` | `TomChipBase` | `TomFilterChip`, `TomChoiceChip`, `TomActionChip`, `TomInputChip`, `TomRawChip` |
| `list` | `TomListBase` | `TomListView`, `TomAnimatedList`, `TomDismissible`, `TomReorderableList`, `TomCupertinoListSection` |
| `tree` | `TomTreeBase` | `TomTreeView`, `TomTreeSliver` |
| `sliver` | `TomSliverBase` | `TomSliverPadding`, `TomSliverFixedExtentList`, `TomSliverPrototypeExtentList`, `TomSliverPersistentHeader`, `TomSliverVisibility` |
| `animated` | `TomAnimatedBase` | `TomAnimatedContainer`, `TomAnimatedOpacity`, `TomAnimatedSwitcher`, `TomHero`, `TomFadeTransition` |
| `effect` | `TomEffectBase` | `TomBackdropFilter`, `TomColorFiltered`, `TomShaderMask`, `TomSelectionArea` |
| `interaction` | `TomInteractionBase` | `TomGestureDetector`, `TomInkWell`, `TomDraggable`, `TomDragTarget`, `TomMouseRegion` |
| `builder` | `TomBuilderBase` | `TomStreamBuilder`, `TomFutureBuilder`, `TomValueListenableBuilder`, `TomLayoutBuilder` |

Twenty rows, twenty sub-folders. The `containers/acl/` subfolder additionally
hosts `TomAclBuilder<T>`, the widget-side bridge to the
[advanced container layout](advanced_container_layout.md) engine.
The [forms](forms.md) module has no row: its fields are not `TomFamilyBase`
subclasses; see
[widget_base.md](widget_base.md#the-widget-family-taxonomy).

**Seventeen wrappers have no row here**, because they extend a Flutter widget
directly and mix in `TomWidgetMixin` instead of a family base. They exist
because their Flutter original must remain a specific subtype for the parent
that accepts it — `Flex` type-checks for `Flexible`, `PopupMenuButton` for
`PopupMenuEntry`, `TabBar` for `Tab`, and so on — so a Tom base class cannot be
inserted above them. In full: `TomAnimatedPositioned`,
`TomAnimatedPositionedDirectional`, `TomCheckedPopupMenuItem`,
`TomCupertinoTabView`, `TomDropdownMenuItem`, `TomExpanded`, `TomFlexible`,
`TomNavigationDestination`, `TomNavigationDrawerDestination`,
`TomPopupMenuDivider`, `TomPopupMenuItem`, `TomRefreshProgressIndicator`,
`TomSnackBar`, `TomSnackBarAction`, `TomSpacer`, `TomTab`, `TomTableCell`.

**A further nine types under `widgets/` are not widgets at all** and so cannot
belong to a family either: `TomDialogs` and `TomMessenger` are static facades,
`TomPageRoute` is a route, and `TomAclBuilder`, `TomDataCell`, `TomDataColumn`,
`TomDataRow`, `TomExpansionPanel` and `TomTreeNode` are plain classes that hold
widgets without being one. Four of the nine — `TomDataCell`, `TomDataColumn`,
`TomDataRow` and `TomExpansionPanel` — nonetheless carry `tomId`/`tomGroup` and
are gated through `TomAuthGate`, which wraps the slot they own; see
[Authorization, groups, and scope](#authorization-groups-and-scope).

273 + 17 + 9 = 299.

## Navigation and messaging

Two of the nine non-widgets are documented here rather than beside the type
they hold, because they exist for the same reason the wrappers do: to give a
Flutter *mechanism* — a route push, a messenger — a Tom-owned surface, so a
screen does not have to reach past the framework.

**`TomPageRoute<T>`** (`navigation/tom_page_route.dart`) is a
`MaterialPageRoute` that carries the active `TomScope` across a push. Flutter
builds a route's child lazily — inside the `Navigator`'s build, not at the push
site — so a screen pushed with a raw `MaterialPageRoute` captures whatever
scope is current *there* (normally `TomScope.defaultScope`) and silently drops
the one that was active when the push happened. `TomPageRoute` captures
`TomScope.current` at construction and re-enters it around the builder, so the
pushed screen resolves its resources and identity against the pushing scope.
Pass `scope:` to override the captured one.

```dart
Navigator.of(context).push(
  TomPageRoute<bool>(builder: (_) => DetailScreen(item: item)),
);
```

**`TomMessenger`** (`dialogs/tom_messenger.dart`) is an `abstract final` class —
a static facade, no state — over `ScaffoldMessenger`. Every method forwards to
the ambient messenger:

| Method | Behaviour |
| --- | --- |
| `showSnackBar(context, snackBar)` | `ScaffoldMessenger.of` — **throws** when none is in scope. |
| `showSnackBarIfPresent(context, snackBar)` | `ScaffoldMessenger.maybeOf` — a no-op returning `null` instead. |
| `showMessage(context, message)` | Wraps the string in a `TomSnackBar`/`TomText`, the one-line case. |

```dart
TomMessenger.showSnackBar(context, TomSnackBar(tomId: 'saveSuccess'));
TomMessenger.showMessage(context, 'Saved.');
```

Reach for `showSnackBarIfPresent` from code paths that may run without a
surrounding `Scaffold` — a field callback, for instance.

## Resource-driven construction

A wrapper resolves its display values from Tom resources **at construction
time** via `TomCtr`, falling back to an explicit argument when one is given:

```dart
TomText(text: 'Hello');        // explicit — no resource lookup for the text
TomText(tomId: 'app.greeting'); // resolves the label from resources by basePath
```

### Text parameters

Every widget of the package takes `params`, the parameters the texts it reads
from resources are rendered with (`${name}` in the kernel's text language,
`tom_core_kernel`'s `doc/resources/text_language.md`):

```dart
// "closeDialog": {"title": "Close ${name}?"}
TomAlertDialog(tomId: 'closeDialog', params: {'name': file.name});
// A value may be a function without arguments, called when a text reads it.
TomText(tomId: 'fileCount', params: {'count': () => files.length});
```

- **Every text and semantics key** the widget reads is rendered with them —
  label, title, hint, helper, tooltip, subtitle, semantic labels — and so is
  the `TomText` a widget puts into an unfilled `child:` / `content:` slot
  (`TomText.defaultFor(..., params)`). Settings read through the text
  resources (`restorationId`, `keyboardType`, `curve`, …) are not.
- **An explicit text wins and is shown as given**, never rendered.
- **When the values are read:** with the texts, at construction. A parent's
  `build` constructs the widget again, so values from the parent's state are
  current on every rebuild, and a function value is called again then. A
  value that changes without a rebuild is shown at the next one.
- Form fields (`TomField.params`), actions (`TomAction.params`), the custom
  widgets (`TomEmptyState`, `TomPrincipalPicker`) and `TomAclBuilder` take
  `params` the same way.

`test/widgets/wrapper_text_params_test.dart` shows one widget per family;
`wrapper_text_keys_test.dart` holds every wrapper to it (txtkeys-10 by
construction, txtkeys-11 by the source).

Nullable resolvers (`TomCtr.intVal`, `TomCtr.textStyle`, …) return `null` when
the key is absent. The `*OrFail` resolvers are for values a widget structurally
requires — but what counts as missing differs by type, and only three of the
four throw for an absent resource:

```dart
TomText();                      // throws — no text and no tomId, nothing to look up
TomText(tomId: 'app.greeting'); // no `app.greeting.label` resource: renders
                                // 'app.greeting.label', it does not throw
TomOpacity(tomId: 'fade');      // no `fade.opacity` resource: throws
```

`textOrFail` returns the key rather than throwing once a `tomId` is present —
deliberately, so a missing translation is visible on screen — while
`colorOrFail`, `doubleOrFail` and `intOrFail` throw for an absent resource as
well as an absent `tomId`. The full matrix is in
[widget_base.md](widget_base.md#resource-resolution-tomctr).

What a *widget* does with a missing text resource is not read off that matrix,
though, because each call site composes the resolver, and the wrappers use
four compositions. Which one a property gets follows from whether the
underlying Flutter widget can do without it:

| Composition | Used for | No `tomId` | `tomId`, no resource |
| --- | --- | --- | --- |
| `x ?? textOrFail(basePath, k)` | a value the widget cannot render without — `TomText.text`, a `TextField` label, `TomTooltip.message` | throws | renders `'<basePath>.<k>'` |
| `x ?? (tomId != null ? textOrFail(basePath, k) : null)` | a value Flutter itself treats as optional — every hint/placeholder, semantic labels, dialog titles | `null`, no lookup | renders `'<basePath>.<k>'` |
| `x ?? textOrFail(basePath, k, supersededBy: w)` | a string paired with a widget slot that renders instead of it — `TomElevatedButton.child` beside `label`, `TomListTile.title` beside its `label` | `''` when `w` is non-null, else throws | `''` when `w` is non-null, else the key |
| `x ?? textOrNull(basePath, k)` | a text most screens leave out — a text field's helper, prefix and suffix, a tile's subtitle | `null`, no lookup | `null`: no such text is shown |

So the visible failure for a missing text resource is the key painted where the
text belongs — never a blank, and never a crash once a `tomId` is present.
`nope.label` renders at the right size in the right place and reads like a
label, so it is easy to miss in review; treat a key on screen as the signal
that a resource was never registered.
`test/widgets/missing_text_resource_test.dart` pins all four compositions.

Construction needs a resource provider installed
(`TomTextResourceProvider.setAppResourceProvider`) but **no** `BuildContext`.

## Text keys per wrapper

The text keys each wrapper reads under its resource path, as the package states
them in `tomWrapperTextKeys` (exported, in `widget_base`): a tool that checks a
resource file reads that map rather than this table, or, when it cannot import
a Flutter package, the same catalogue as data in
`lib/resources/tom_flutter_ui_text_keys.json` (`buildkit :tom-resources` does;
`test/widget_base/text_keys_file_test.dart` keeps the file equal to the map). A **required** key is read
whenever the wrapper has a `tomId` and no explicit value, and a missing resource
shows the dotted key on screen; a widget passed for the same slot takes its
place. An **optional** key is used only when its resource exists. Keys marked
*(semantics)* are read by assistive technology only; keys marked *(setting)* are
values read through the text resources and never shown, so they are not
translated. `child.` and `content.` keys belong to the `TomText` a wrapper puts
into its slot when no child is given.

Not read from resources, by design: a text field's counter (Flutter writes the
character count there) and its error text (what validation reports).

A `TomTab` reads its `text` only when it has neither a `text` nor a `child`:
`Tab` takes one of the two, so a given one wins and nothing is read.

A text field whose element is a search box — its `tomId`'s last segment ends
in `SearchField`, as in `TomTextField(tomId: 'querySearchField')` — reads its
`hint`, required there since it is the field's only caption, and no `label`,
and shows no label even when the resource file holds one. A labelled field's
`hint` is optional: the label says what goes in. Such element-kind variants are in
`tomWrapperTextKeysBySuffix` (`wrappersBySuffix` in the data file), and
`tomWrapperTextKeysFor(wrapper, tomId: ...)` answers the keys for a given id;
the table lists the default keys.

Two components read texts under a path of their own without being widget
wrappers, and are listed apart in `tomComponentTextKeys` (`components` in the
data file): `TomEmptyState` reads `title` (required), `description` and
`actionLabel` when it is constructed; a `TomAction` reads `label`, `tooltip`
and `icon` (a setting: an icon name, never shown) when they are asked for.

A wrapper not listed reads no text. Form fields (`forms/`) read their own
keys — `label`, `description`, `hint`, `tooltip` — through `TomFormLabels` and
the field anatomy, and are not part of this table.

| Wrapper | Required | Optional |
| --- | --- | --- |
| `TomAboutDialog` | `applicationLegalese`, `applicationName`, `applicationVersion` | — |
| `TomAboutListTile` | — | `applicationLegalese`, `applicationName`, `applicationVersion` |
| `TomActionChip` | `label` | `tooltip` |
| `TomAlertDialog` | `title` | `semanticLabel` (semantics) |
| `TomAnimatedIcon` | — | `semanticLabel` (semantics) |
| `TomAnimatedPositioned` | `child.label` | `child.semanticsLabel` (semantics) |
| `TomAnimatedPositionedDirectional` | `child.label` | `child.semanticsLabel` (semantics) |
| `TomAppBar` | `label` | — |
| `TomAssetImage` | `semanticLabel` (semantics) | — |
| `TomBackdropFilter` | — | `blendMode` (setting) |
| `TomBadge` | `label` | — |
| `TomBanner` | `message` | — |
| `TomCheckboxListTile` | `label` | `subtitle` |
| `TomCheckboxMenuButton` | `label` | — |
| `TomChip` | `label` | — |
| `TomChoiceChip` | `label` | — |
| `TomCircularProgressIndicator` | `label` (semantics) | `semanticsLabel` (semantics), `semanticsValue` (semantics) |
| `TomCupertinoActionSheet` | `title` | — |
| `TomCupertinoAlertDialog` | `title` | — |
| `TomCupertinoButton` | `label` | — |
| `TomCupertinoCheckbox` | — | `semanticLabel` (semantics) |
| `TomCupertinoExpansionTile` | `label` | — |
| `TomCupertinoListTile` | `label` | `subtitle` |
| `TomCupertinoNavigationBar` | — | `previousPageTitle` |
| `TomCupertinoNavigationBarBackButton` | — | `previousPageTitle` |
| `TomCupertinoSearchTextField` | `hint` | — |
| `TomCupertinoSliverNavigationBar` | — | `previousPageTitle` |
| `TomCupertinoTextField` | `hint` | — |
| `TomCupertinoTextFormFieldRow` | `hint` | — |
| `TomDataColumn` | — | `tooltip` |
| `TomDatePickerDialog` | — | `cancel`, `confirm`, `errorFormat`, `errorInvalid`, `fieldHint`, `fieldLabel`, `help`, `keyboardType` (setting) |
| `TomDateRangePickerDialog` | — | `cancel`, `confirm`, `errorFormat`, `errorInvalid`, `errorInvalidRange`, `fieldEndHint`, `fieldEndLabel`, `fieldStartHint`, `fieldStartLabel`, `help`, `keyboardType` (setting), `save` |
| `TomDragTarget` | — | `hitTestBehavior` (setting) |
| `TomDrawer` | `label` (semantics) | `semanticLabel` (semantics) |
| `TomDropdownButton` | `hint` | — |
| `TomDropdownButtonFormField` | `label` | — |
| `TomDropdownMenu` | `label` | `error`, `helper`, `hint` |
| `TomDropdownMenuEntry` | `label` | — |
| `TomDropdownMenuFormField` | `label` | `helper`, `hint` |
| `TomElevatedButton` | `label` | — |
| `TomExpanded` | `child.label` | `child.semanticsLabel` (semantics) |
| `TomExpansionTile` | `label` | — |
| `TomFadeInImage` | `imageSemanticLabel` (semantics) | — |
| `TomFileImage` | `semanticLabel` (semantics) | — |
| `TomFilledButton` | `label` | — |
| `TomFilterChip` | `label` | `deleteButtonTooltipMessage` |
| `TomFlexible` | `child.label` | `child.semanticsLabel` (semantics) |
| `TomFloatingActionButton` | — | `label`, `tooltip` |
| `TomGridView` | — | `restorationId` (setting) |
| `TomIcon` | `semanticLabel` (semantics) | — |
| `TomIconButton` | — | `tooltip` |
| `TomImage` | `semanticLabel` (semantics) | — |
| `TomImageIcon` | `semanticLabel` (semantics) | — |
| `TomInputChip` | `label` | `deleteButtonTooltipMessage`, `tooltip` |
| `TomInputDatePickerFormField` | `label` | `errorFormat`, `errorInvalid`, `hint` |
| `TomLicensePage` | — | `applicationLegalese`, `applicationName`, `applicationVersion` |
| `TomLinearProgressIndicator` | `label` (semantics) | `semanticsLabel` (semantics), `semanticsValue` (semantics) |
| `TomListTile` | `label` | `subtitle` |
| `TomListView` | — | `restorationId` (setting) |
| `TomListWheelScrollView` | — | `restorationId` (setting) |
| `TomMenuAcceleratorLabel` | `label` | — |
| `TomMenuItemButton` | `label` | — |
| `TomMouseRegion` | — | `hitTestBehavior` (setting) |
| `TomNestedScrollView` | — | `restorationId` (setting) |
| `TomNetworkImage` | `semanticLabel` (semantics) | `src` (setting) |
| `TomObsText` | `label` | `semanticsLabel` (semantics) |
| `TomOutlinedButton` | `label` | — |
| `TomPopupMenuButton` | — | `tooltip` |
| `TomRadioListTile` | `label` | `subtitle` |
| `TomRadioMenuButton` | `label` | — |
| `TomRawChip` | `label` | `deleteButtonTooltipMessage`, `tooltip` |
| `TomRefreshIndicator` | `label` (semantics) | `semanticsLabel` (semantics), `semanticsValue` (semantics) |
| `TomRefreshProgressIndicator` | — | `semanticsLabel` (semantics), `semanticsValue` (semantics) |
| `TomReorderableListView` | — | `restorationId` (setting) |
| `TomScaffold` | — | `restorationId` (setting) |
| `TomSearchAnchor` | `hint` | — |
| `TomSearchBar` | `hint` | — |
| `TomSelectableText` | `label` | `semanticsLabel` (semantics) |
| `TomSensitiveContent` | — | `sensitivity` (setting) |
| `TomShaderMask` | — | `blendMode` (setting) |
| `TomSimpleDialog` | `title` | `semanticLabel` (semantics) |
| `TomSingleChildScrollView` | — | `restorationId` (setting) |
| `TomSlider` | — | `label` |
| `TomSliverAppBar` | `label` | — |
| `TomSnackBar` | `content.label` | `content.semanticsLabel` (semantics) |
| `TomSnackBarAction` | `label` | — |
| `TomSubmenuButton` | `label` | — |
| `TomSwitchListTile` | `label` | `subtitle` |
| `TomTab` | `text` | — |
| `TomTableCell` | `child.label` | `child.semanticsLabel` (semantics) |
| `TomText` | `label` | `semanticsLabel` (semantics) |
| `TomTextButton` | `label` | — |
| `TomTextField` | `label` | `helper`, `hint`, `obscuringCharacter` (setting), `prefix`, `restorationId` (setting), `suffix` |
| `TomTextFormField` | `label` | `helper`, `hint`, `initialValue`, `prefix`, `suffix` |
| `TomTimePickerDialog` | — | `cancel`, `confirm`, `errorInvalid`, `help`, `hourLabel`, `minuteLabel` |
| `TomTooltip` | `tooltip` | — |
| `TomTweenAnimationBuilder` | — | `curve` (setting) |

`test/widgets/wrapper_text_keys_test.dart` holds `tomWrapperTextKeys` to the
wrappers, by building each with a resource provider that records the keys it is
asked for, and holds this table to the map.

## Authorization, groups, and scope

`effectiveAuthState` composes, in order: resource auth for `basePath`, the
`tomGroup` mode, the per-widget `authorizer`, and the build-time
`uiStateController` (narrows only). At render time `TomPolicyNodeBase` maps the result —
`none` → `SizedBox.shrink`, `disabled` → greyed `AbsorbPointer`, `read` → the
read-only style, `full` → the content. The resolution itself is pure:

```dart
TomAuthorization.adapter = myAdapter; // 'save' → read
TomElevatedButton(tomId: 'save', onPressed: save, child: saveLabel)
    .effectiveAuthState; // TomAuthState.read
```

Membership in a `TomAuthorizationGroup` narrows (or replaces/lifts) the member per the
group mode, and constructing a widget inside `TomScope.withScope('settings', …)`
prefixes its `basePath` (`settings.<tomId>`) — see [groups](groups.md) and
[widget_base](widget_base.md) for the full resolution rules.

A handful of wrappers cannot be policy nodes at all — `TomDataCell`,
`TomDataColumn`, `TomDataRow` and `TomExpansionPanel` extend Flutter classes
that are not widgets, and `TomSnackBar`, `TomSnackBarAction`,
`TomAnimatedPositioned` and `TomAnimatedPositionedDirectional` extend widgets
whose `State` is framework-private. They accept the same four inputs
(`tomId`/`tomGroup`/`scope`, `authorizer`, `uiStateController`) and put a
[`TomAuthGate`](groups.md#tomauthgate) in the slot they own, so they compose
the same four layers and get the same four treatments — a `disabled` cell is
dimmed and unclickable, not merely visible. The two whose extent Flutter fixes
before they can hide report instead of rendering: filter `TomDataRow` and
`TomDataColumn` on `isVisible`, and `TomMessenger` declines a `none`
`TomSnackBar` at the moment of presentation. `TomDataCell.empty` renders
nothing either way but answers `authState` from all four layers like the rest.
`test/widgets/wrapper_auth_layers_test.dart` pins the treatments and both
narrowing layers.

## Dependencies

| Dependency | Kind | Imported by | For |
| --- | --- | --- | --- |
| `dart:io` | dart | `images/tom_images.dart` | `File` |
| `dart:ui` | dart | `effects/tom_effects.dart`, `images/tom_images.dart`, `inputs/tom_inputs.dart` | `Color`, `Image`, `ImageFilter`, `Offset`, `Radius`, `Rect` |
| `cupertino_ui` | package | 10 of 24 files | the Cupertino widgets the wrappers delegate to |
| `flutter` | package | 13 of 24 files | `widgets.dart`, `services.dart` and `rendering.dart` — the framework widgets every wrapper delegates to |
| `material_ui` | package | 20 of 24 files | the Material widgets the wrappers delegate to |
| `tom_core_kernel` | package | 22 of 24 files | `TomAuthState`, `TomAuthorization`, `TomAuthorizationGroup`, `TomScope`, `TomTextResourceProvider`, and the authorizer/UI-state types |
| [advanced_container_layout](advanced_container_layout.md) | module | `containers/acl/tom_acl.dart` | `AclBorderKind`, `AclBorderStyle`, `AclBuilder`, `AclDensity`, `AclDirection`, `AclFormFactor` |
| [groups](groups.md) | module | 8 of 24 files | `TomAuthGate`, `TomWidgetMixin` |
| [observing](observing.md) | module | `labels/tom_labels.dart` | `TomObserving`, which `TomObsText` builds its `TomText` in |
| [resource_auth](resource_auth.md) | module | `images/tom_images.dart` | `TomIcon`'s icon table, through `tom_icons.dart` |
| [theme](theme.md) | module | `animated/tom_animated.dart`, `builders/tom_builders.dart`, `containers/acl/tom_acl.dart`, `images/tom_images.dart`, `lists/tom_lists.dart`, `navigation/tom_navigation.dart` | `TomThemeScope` (`containers/acl/tom_acl.dart`); `TomAccessibility.motion`, the reduced-motion duration of the animated, builder, navigation, list and image wrappers |
| [widget_base](widget_base.md) | module | 21 of 24 files | the family base classes, `TomCtr`, and the style resolvers; `../groups/...` for `TomWidgetMixin`; `../theme/...` for the read-only style used by the readonly treatment |

> Family membership, `basePath`, `effectiveAuthState`, and resource resolution
> are all pure (no widget tree), but the package barrel pulls in
> `flutter/material` (→ `dart:ui`), so run the example under the Flutter
> toolchain — see [`example/widgets/widgets_example.dart`](../example/widgets/widgets_example.dart),
> exercised by `flutter test`. Visual rendering is covered by the per-widget
> `testWidgets` suites and the `gallery_demo.dart` demo.
