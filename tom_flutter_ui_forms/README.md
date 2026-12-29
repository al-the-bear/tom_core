# tom_flutter_ui_forms

Published on pub.dev as [`tom_flutter_ui_forms` 2.0.0](https://pub.dev/packages/tom_flutter_ui_forms).

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and published on pub.dev.
>
> **⚠️ Work in progress — unstable API.** The Tom Core packages are under active
> development and not yet stable. Their version numbers carry no promise about
> API maturity: they are publishing counters, not semver. The patch number is
> bumped on every change — **including breaking changes** — so a patch bump may
> break you. Expect the public surface to shift without notice. Not recommended
> for production use yet.

The declarative form system of [Tom Flutter UI](../tom_flutter_ui/README.md)
and the widget base it stands on, as a package of its own, so an application
that needs forms resolves neither the rest of the widget kit nor the kernel's
token handling.

## Overview

A settings screen or a data-entry dialog needs typed, observable form fields,
their labels, styling and validation, and the authorization every Tom widget
resolves. Taking them from `tom_flutter_ui` brings the whole widget kit and
`tom_core_kernel` with them, and through the kernel `tom_crypto`,
`pointycastle`, `asn1lib` and `dart_jsonwebtoken`, which a form never calls.
Tree-shaking keeps them out of a release binary, but not out of what the
application must resolve, audit for licences and analyse. This package holds
the forms and what they stand on, on
[`tom_core_kernel_base`](../tom_core_kernel_base/README.md), and nothing else:

- **Forms** — `TomForm`, the Material and Cupertino form fields,
  `TomFormFieldFamily`, `TomFormLabels`, decoration, style, validation,
  selection sources, form events, the file fields and the list forms.
- **The widget base** — `TomNodeBase`, `TomFamilyBase`, the construction
  helpers (`TomCtr`), scope paths, the authorization layers and the text-key
  catalogues every Tom widget inherits.
- **Actions** — `TomAction`, `TomActionController` (a form is one), the
  transactions and the undo history, on `tom_undo`.
- **Groups, theming and resource resolution** — `tomGroup` membership,
  `TomTheme`, and the colours, icons and configuration resolved by `tomId`.

`tom_flutter_ui` depends on this package and re-exports all of it, and keeps
a forwarding library under its URI of each library here, so a package that
imports `tom_flutter_ui` sees the same types under the same URIs. Each type is
declared once, here.

The file fields take a `TomFileTransferClient`, the interface in
`tom_core_kernel_base`; an application that wants the HTTP implementation,
`TomHttpFileTransferClient`, takes it from `tom_core_kernel`.

## Installation

```yaml
dependencies:
  tom_flutter_ui_forms: ^2.0.0
```

```dart
import 'package:tom_flutter_ui_forms/tom_flutter_ui_forms.dart';
```

The barrel exports the kernel types its signatures name
(`lib/src/kernel_types.dart`), so `TomScope`, `TomAuthState` and the
observables are reachable from the same import.

## Dependencies

Flutter, `tom_core_kernel_base`, `tom_undo` (the action history) and
`cupertino_icons` (the font the Cupertino fields' icons bind to), and nothing
else: no `tom_core_kernel`, no `tom_flutter_ui`, no `tom_crypto`, no HTTP
client. `test/supply_chain_test.dart` holds both the sources and the dependency
closure to that.

## Documentation

The modules are documented with `tom_flutter_ui`, which remains their
documented surface: each module's guide under
[`tom_flutter_ui/doc/`](../tom_flutter_ui/doc/) (`forms.md`, `widget_base.md`,
`actions.md`, `groups.md`, `theme.md`, `resource_auth.md`) and its API summary
under [`tom_flutter_ui/doc/api/`](../tom_flutter_ui/doc/api/) covers the types
this package holds. The examples are here, under `example/`.

## Tests

```bash
cd tom_flutter_ui_forms
flutter test
```

The tests of this package's code live here; the tests that exercise it
together with `tom_flutter_ui`'s own widgets live there.
`test/supply_chain_test.dart` holds the package's purpose, and
`buildkit :build --profile web-consumer` builds a minimal web application
that takes only this package and fails when its closure holds a crypto or JWT
package. `buildkit :regenerate --only icons,colors` rewrites the resource
tables from the Flutter libraries the package resolves.

---

Part of [Tom Core](../README.md).
