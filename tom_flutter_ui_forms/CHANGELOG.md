## 2.2.0

### Changed — one breakpoint scale

- **`TomBreakpoint.tablet` defaults to 1024** (was 900); `mobile` (600) and
  `desktop` (1200) are unchanged, and `reset()` restores 600 / 1024 / 1200.
  The ladder is the package's one breakpoint scale: tom_flutter_ui's
  `AclDeviceContext.resolveFormFactor` reads phone below `mobile`, tablet below
  `tablet` and desktop from there, so one `TomBreakpoint.configure` call moves
  the form styling's `@bp` entries and the layout's form factors together. A
  style resource's `@bp.tablet` entry now applies from 1024 px.

## 2.1.0

### Added — accessibility

- **Withheld states are announced.** Every visible widget built on
  `TomPolicyNodeBase` gets a semantics node named by its resource path
  (`Semantics.identifier`), marked read-only in `read` and not enabled in
  `disabled`, also when a family overrides `buildReadonly` / `buildDisabled`.
  `TomWidgetMixin.applyAuthState` and the form fields' anatomy announce the
  same. `TomStateStyle.announce` is the helper; `TomStateStyle.apply` takes the
  state to announce beside the treatment. Before, the two states were only
  dimmed and blocked.
- **`TomContrast`**: WCAG 2.2 contrast ratios, the report of a `ColorScheme`'s
  pairs at AA or AAA (`TomContrastReport`, `TomContrastCheck`,
  `TomContrastLevel`, `TomContrastUse`), and `ensure` / `enforce` /
  `darkVariant` / `highContrast` to derive schemes that keep it.
- **`TomThemeSpec`**: `contrastReport`, `toAccessibleThemeData`,
  `toDarkThemeData` (a dark variant that passes AA) and
  `toHighContrastThemeData` (AAA). `toThemeData` keeps Material's padded tap
  targets on every platform.
- **`TomAccessibility`** (reduced motion, high contrast, the 44-pixel target
  size) and **`TomTapTarget`**, a tappable area of at least 44 × 44 logical
  pixels announced as a button. The Cupertino form fields' tiles and the
  expandable list form's summary rows are built on it.

### Fixed

- **Action transactions recover from a throw.** A throwing `execute` inside
  `TomActionTrigger.trigger` rolls back what the transaction recorded;
  `TomActionTransaction.run` refuses a committed or rolled-back transaction
  before executing; a failed undo of a transaction that cannot be redone drops
  it from `TomUndoHistory`, which stays usable; `push` refuses an undone
  transaction.
- **`TomAction.authorizer` follows the group ceiling.** It is built over
  `effectiveAuthState`, as `isAuthorized` is, so a button bound to it is
  disabled when a `TomAuthorizationGroup` disables or hides the action and the
  trigger refuses it.

## 2.0.0

### Changed — Flutter 3.50 and the standalone Material library

- Requires Dart `^3.14.0` and Flutter `>=3.50.0`.
- Built on `package:material_ui` / `package:cupertino_ui` instead of the SDK's
  `package:flutter/material.dart` / `package:flutter/cupertino.dart`. Their
  types are distinct from the SDK's: an application passes a `ThemeData`, a
  `TextStyle` theme or an `Icons` constant from `material_ui`, so it imports
  `material_ui` too. An application still on the SDK's Material library stays
  on 1.x.
- Depends on `listen`, where Flutter 3.50 declares `ChangeNotifier` and
  `Listenable`, which the reflection segment imports.
- Constructors that kept a nullable argument in a private field take it as a
  private initializing formal (`this._padding`); the parameter keeps its
  public name.

## 1.1.0

### Added — the theme as a resource

- `TomThemeResources` (module `theme`): an application's theme kept as a JSON
  resource, one section per brightness and a `shared` one. It builds the
  `ColorScheme` (`colorScheme.seed` and any role), the `TextTheme`
  (`textTheme.<role>`), the `ThemeData` (with `visualDensity`) and the
  `TomTheme` (`tomTheme.readonly` / `.disabled`); the application's own values
  are read with `color`, `colors`, `number` and `textStyle` (which also reads
  `fontFamily` and `fontFamilyFallback`); `overlaidWith` lays an override file
  over it. Colours resolve without an installed colour adapter.

### Added — the reflection segment

- The package's reflection segment, `lib/src/tom_flutter_ui_forms.reflection_segment.dart` with
  its manifest (`reflection_segment: true` in `build.yaml`): the reflection data of the package's
  own `@tomReflector` classes, which every seed reaching the package links against.
  `tom_reflection` ^1.1.0 and `meta` are declared dependencies, as the segment imports them.

## 1.0.1

### Changed

- **Breaking:** the text-key catalogue (`tomWrapperTextKeys`) records the
  key Flutter names the label assistive technology reads: `TomIcon` and
  `TomImage` read `semanticLabel`, `TomFadeInImage` `imageSemanticLabel`
  (`FadeInImage`'s name), no longer `alt`, as the other image and icon
  wrappers already did (tom_flutter_ui 1.18.0).

## 1.0.0

### Added

- **The package.** The form system of `tom_flutter_ui` and the widget base it
  stands on, moved out of `tom_flutter_ui` (`tom_flutter_ui` 1.17.0 depends on
  and re-exports it): the modules `forms`, `widget_base`, `actions`,
  `groups`, `resource_auth` and `theme`, and the kernel bridge
  `kernel_types.dart`, now exporting from `tom_core_kernel_base`. It depends
  on Flutter, `tom_core_kernel_base`, `tom_undo` and `cupertino_icons`: no
  `tom_core_kernel`, no `tom_flutter_ui`, no crypto or JWT package
  (`test/supply_chain_test.dart`).
- The file field reports a rejected file on the nearest `ScaffoldMessenger`
  directly instead of through `TomMessenger`, which belongs to the widget
  kit's dialogs.
