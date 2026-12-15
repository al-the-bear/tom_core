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
