## 1.0.0

### Added

- **The package.** The part of `tom_core_kernel` a user interface takes,
  moved out of the kernel (`tom_core_kernel` 1.15.0 depends on and
  re-exports it): the observables, the text resources and their text
  language, the scopes, the authorization model of `security/` with the
  access controls and principals it evaluates, the file-transfer value types
  and the `TomFileTransferClient` interface, the exception base with
  `TomServerCallError`, the reflector and annotations, the JSON converter the
  observables use, the tenant context, and the timezone-aware instants. It
  depends on `tom_basics`, `tom_reflection`, `meta`, `stack_trace`,
  `timezone`, `intl` and `yaml`: no `tom_crypto`, no HTTP client of its own,
  no `dart:io` (`test/supply_chain_test.dart`).
