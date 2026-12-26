# Changelog

## 0.4.1

- Takes tom_crypto 1.18.0: `TomTestKeys.rsaPrivateKeyPem` is a PKCS #1
  `RSA PRIVATE KEY` that OpenSSL and BoringSSL read, `rsaPublicKeyPem` a PKCS #1
  `RSA PUBLIC KEY`.

## 0.4.0

### Added

- **`TomTestKeys`**: keys a test signs and encrypts with — an RSA pair and an
  HMAC secret generated once per test process, never committed, never the
  development keys of the machine — with `configuration` (HS256),
  `rsaPrivateKeyPem` / `rsaPublicKeyPem`, and `useTemporaryDevelopmentKeys()`,
  which points tom_crypto's `TomDevelopmentKeys` at a temporary folder for the
  tests of a file, so a development fallback never writes into the user's
  `~/.tom/dev_keys`. Requires tom_crypto ^1.16.0.

## 0.3.0

### Added

- **The Docker check**, re-exported from `tom_test_support` 0.10.0:
  `tomDockerStatus` / `tomDockerStatusSync` say whether a Docker suite can
  run and otherwise which of two things is wrong — `docker CLI not found
  (PATH=...; tried ...)` or `the docker daemon does not answer (docker info:
  ...)`; a CLI off PATH (a Dock-launched editor) is found and used.
- `TomTestDatabase.skipReason()` adds why Docker cannot start the database
  when it cannot.

## 0.2.0

### Added

- **SQLite in `TomTestDatabase`**: the engine `sqlite` (`<prefix>_ENGINE`, or
  `defaultEngine: 'sqlite'`) needs no server — the suite's database is the file
  `sqliteFile` in the system's temporary directory, removed with its journal
  files when the group ends; tenant schemas and databases are not available
  there (`UnsupportedError`), and `twoPhaseSkipReason` says SQLite has no
  two-phase commit.

### Fixed

- The example no longer carries a type check that was always true.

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
