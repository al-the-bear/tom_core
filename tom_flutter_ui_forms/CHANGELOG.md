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
