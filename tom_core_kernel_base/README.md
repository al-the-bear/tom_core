# tom_core_kernel_base

Published on pub.dev as [`tom_core_kernel_base` 1.5.2](https://pub.dev/packages/tom_core_kernel_base).

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and published on pub.dev.
>
> **⚠️ Work in progress — unstable API.** The Tom Core packages are under active
> development and not yet stable. Their version numbers carry no promise about
> API maturity: they are publishing counters, not semver. The patch number is
> bumped on every change — **including breaking changes** — so a patch bump may
> break you. Expect the public surface to shift without notice. Not recommended
> for production use yet.

The part of the [Tom Core kernel](../tom_core_kernel/README.md) a user
interface takes, as a package of its own, so a package that needs only these
types resolves none of the kernel's token handling.

## Overview

A form field or a settings screen uses a handful of kernel types: observables,
text resources, scopes, the authorization model and the file-transfer
contract. Taking them from `tom_core_kernel` brings the kernel's whole
dependency graph with them: `tom_crypto`, `pointycastle`, `asn1lib` and
`dart_jsonwebtoken`, which such a package never calls. Tree-shaking keeps them
out of a release binary, but not out of what the package must resolve, audit
for licences and analyse. This package holds those types and what they need,
and nothing else:

- **Observables** — `TomObservable` and the value types (`TomString`,
  `TomInt`, `TomList`, `TomMap`, `TomClass`, the zoned dates, ...), with the
  reflector and annotations they are built on (`TomReflector`,
  `@tomReflector`) and the JSON converter they use.
- **Text resources** — `TomTextResourceProvider`, the resource hierarchies
  (`TomResourceHierarchy`, `TomResourceSource`), the resource context, the
  text language (`TomTextTemplate`, `TomTextFunctions`) and `TomTexts`.
- **Scopes** — `TomScope` and the scope ids.
- **The authorization model** — `TomAuthState`, `TomAuthorizable`,
  `TomAuthorization`, `TomAuthorizationGroup`, `TomAuthorizationAdapter`,
  `TomAuthorizer`, `TomUIStateController`, with the access controls and
  principals they evaluate, and the authorization catalogue an application's
  authorization file is read into (`TomCatalogueAuthorization` with its
  adapter and exception, `TomUiElementNames`, `TomAuthTags`).
- **The file-transfer contract** — the transfer value types and the
  `TomFileTransferClient` interface (the HTTP implementation stays in the
  kernel).
- **The exception base** — `TomException` and `TomServerCallError`.
- **Timezone-aware values** — `TomTimezoned`, `TomZonedDate`, `TomZonedTime`,
  `TomZonedDateTime` and the time-zone database setup.

`tom_core_kernel` depends on this package and re-exports all of it, and keeps
a forwarding library under the kernel's URI of each library here, so a package
that imports the kernel sees the same types under the same URIs. Each type is
declared once, here.

## Installation

```yaml
dependencies:
  tom_core_kernel_base: ^1.5.2
```

```dart
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';
```

Like the kernel's barrel, this one re-exports `tom_basics` and
`tom_reflection`.

## Dependencies

`tom_basics`, `tom_reflection`, `meta`, `stack_trace`, `timezone`, `intl` (the
text language's number and date formats) and `yaml` (resource files in YAML),
and nothing else: no `tom_crypto`, no HTTP client of its own, no `dart:io`.
`test/supply_chain_test.dart` holds both the sources and the dependency
closure to that.

## Documentation

The modules are documented with the kernel, which remains their documented
surface: each module's guide under
[`tom_core_kernel/doc/`](../tom_core_kernel/doc/) and its API summary under
[`tom_core_kernel/doc/api/`](../tom_core_kernel/doc/api/api_summary_index.md)
covers the types this package holds.

## Tests

```bash
cd tom_core_kernel_base
dart test
```

The unit tests of this package's code live here; the tests that exercise it
together with the kernel's own modules live in the kernel. A few tests here
read the modules' documents, so they run in the repository, with
`tom_core_kernel` beside this package. `supply_chain_test.dart` holds the
package's purpose, and the build profiles `web-js` and `web-wasm`
(`buildkit :build --profile web-js`, `--profile web-wasm`) compile a probe
importing the whole barrel with `dart compile js` and `dart compile wasm`.

---

Part of [Tom Core](../README.md).
