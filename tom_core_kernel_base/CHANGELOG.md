## 1.6.0

### Added

- **The server's step-up demand** (`security/step_up_demand.dart`):
  `TomStepUpDemand` (`authentication.step_up.required`, its class and age,
  `fromResponseBody`) and `TomStepUpRequiredError`, moved here from
  `tom_core_kernel` so the UI packages, which reach the kernel only through
  this package, can name them in a step-up hand-off.

## 1.5.2

### Fixed

- **WebAssembly builds load the time-zone database from the network**
  (`timezoned/timezones.dart`): the web initializer is chosen on
  `dart.library.js_interop`, which JavaScript and WebAssembly builds share,
  instead of `dart.library.js`, which is false under WebAssembly. A
  WebAssembly build took the embedded copy, and pub.dev's analysis followed the
  web arm to `dart:js` and marked every importer as incompatible with
  WebAssembly. `test/timezoned_browser_test.dart` runs the browser arm with
  `dart test -p chrome` and `-p chrome -c dart2wasm`.

## 1.5.1

### Fixed

- **No `dart:io` in the package again** (`resources/device_time_zone.dart`):
  1.5.0 read the zone the system names from `TZ`, `/etc/localtime` and
  `/etc/timezone` through `dart:io`, which the supply-chain rule forbids.
  On a desktop or a phone `tomDeviceTimeZone` now finds the device's zone by
  its offsets alone, checked in every week of the coming year, so the day
  daylight saving starts counts too: a time formats alike in the zone found
  and in the one the system names. In a browser it still takes the zone the
  browser names.

## 1.5.0

### Added

- **The reader's time zone from the device** (`resources/device_time_zone.dart`):
  `tomDeviceTimeZone` answers the IANA id of the zone whose wall clock Dart's
  local time reads: the id the system names (the browser's, `TZ`,
  `/etc/localtime`) when its offsets agree with the local time now and half a
  year later, else the first zone of the database that does, else `UTC`.
  `tomSetReaderTimeZone` sets up the time-zone database and sets the reader's
  zone (`TomResourceContext.setTimeZone`) to it, or to the id given: what a
  composition root awaits beside its text install, so a time a text formats
  reads in the device's zone.

## 1.4.0

### Added

- **Data-scoped grants** (`security/data_scoped_grants.dart`): a resource key
  with typed parameters (`TomParameterizedResourceKey`, `TomResourceParameter`:
  enumeration, string, integer, decimal, date), declared in
  `TomDataScopedKeys`; a grant binding each parameter to one value, `*`, a set,
  one comparison or a closed range (`orders.region:{north,east}.amount:<=10000`),
  parsed with `TomDataScopedGrant.parse`, which refuses a binding outside its
  type (`TomDataScopedGrantException`, `security.data_scoped_grant.*`);
  `TomAccessControlInformation.dataScopedGrants` and `holdsDataScopedKey`, the
  local check; `TomDataScopedGrantConformance`, the cases every evaluator —
  Tom UAM's server included — answers alike.

## 1.3.0

### Changed

- **Every read of the current time goes through tom_basics' `TomClock`**
  (tom_basics ^3.7.0): `TomZonedDateTime.now` and the other "now" values, the
  zone offset in effect, a transferred file's `storedAt`, and the text
  language's `now` read `TomClock.current`, so a test installation that moves
  its clock moves them.

## 1.2.0

### Added

- **The authorization catalogue**, moved from `tom_core_kernel` (1.15.2
  re-exports it and keeps a forwarding library at the old URI):
  `TomCatalogueAuthorization` with `TomCatalogueAuthorizationAdapter` and
  `TomCatalogueAuthorizationException`, the catalogue nodes, fallbacks, path
  patterns and grades, `TomAuthTags` and `TomUiElementNames`
  (`security/catalogue_authorization.dart`). It imports nothing the base
  lacks, so a package that grades its widgets from an authorization file no
  longer needs the full kernel.

### Added — the reflection segment

- The package's reflection segment, `lib/src/tom_core_kernel_base.reflection_segment.dart` with
  its manifest (`reflection_segment: true` in `build.yaml`, tom_reflection_generator 1.12.0 and
  later): the reflection data of the package's own `@tomReflector` classes. A program's seed is
  linked against it and holds only the classes no segment holds. `tom_reflection` ^1.1.0, the
  runtime with the segment registry.

## 1.1.0

### Changed

- **`tomReflector` covers the types its classes' members name one level
  deep, not their whole closure.** The reflector carried
  `typeAnnotationDeepQuantifyCapability`, which covers every class a covered
  class's members name, then every class *those* classes' members name, and
  so on. In a Flutter application that pulled most of the Flutter and
  `dart:ui` API into each generated `*.reflection.dart` (a tom_core sample's
  seed: 769 class mirrors, 328,000 lines). The reflector now keeps
  `typeAnnotationQuantifyCapability` only: an annotated class, its
  superclasses and the classes its fields, parameters and return types name
  (with their type arguments) are covered. The same seed has 331 class
  mirrors and 106,000 lines; the 45 seeds of tom_core together go from 4.7 to
  2.3 million lines. Nothing in tom_core and its samples navigated further:
  the JSON converter only converts annotated classes, and every suite and
  live runner passes on the regenerated seeds.

  What it means for you: after you regenerate your seeds, a class that is
  neither annotated nor named by a member of an annotated class is no longer
  reflectable. Annotate it with `@tomReflector` if your code reflects it.
- The redundant `typeRelationsCapability` and `metadataCapability` are gone
  from the list; `typingCapability` already implies both.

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
