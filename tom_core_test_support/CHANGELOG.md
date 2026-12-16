## 0.1.0

### Added

- **The package**: test doubles for kernel and server suites, as a
  development dependency.
- `TomTestClock`: tom_core_kernel's `TomControllableClock` with test support
  on, set to the test's time (frozen unless asked to run), `time` to read and
  set it, callable as a `DateTime Function()`, `install()` as
  `TomClock.current` for the test.
- `TomTestDatabase`: a database of the suite's own on MariaDB or PostgreSQL,
  created and dropped by the suite, coordinates from the environment under a
  prefix (defaults: the package's compose files), `skipReason()` when no server
  answers, tenant schemas for a schema-per-tenant layout, canonical DDL for
  both databases (`execute`).
- `TomRecordingHttpClient`, `TomRecordingHttpClientFactory`,
  `tomJsonResponse`: an HTTP client answering from the test and keeping every
  request.
- `TomTestTotp`: second-factor codes for a fixture secret at the framework
  clock's time.
- The framework's in-memory doubles re-exported: `TomMemoryMessageTransport`,
  `TomWebAuthnSoftwareAuthenticator`, the memory stores of kernel and server.
