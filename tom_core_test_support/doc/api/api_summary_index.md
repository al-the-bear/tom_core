# Tom Core Test Support API Reference: Index

API summaries for `tom_core_test_support` — test doubles for kernel and server
suites. The barrel (`lib/tom_core_test_support.dart`) exports one module,
documented here.

Each summary follows the standard format (Overview with source paths, class
hierarchy, per-class constructors and members, and top-level
functions/constants). Only public members are listed; `_`-prefixed
declarations are omitted.

## Quick Navigation

| Module | Summary | What it provides |
| --- | --- | --- |
| Test Support | [api_summary_test_support.md](api_summary_test_support.md) | The test clock, the per-suite test database, the recording HTTP client, TOTP codes at the clock's time, the test process's keys, and the framework's in-memory doubles. |

## Modules

### Test Support (`lib/src/`)

| Type | Kind | Description |
| --- | --- | --- |
| `TomTestClock` | class | The framework's controllable clock with test support on, set and frozen at the test's time; callable; `install()` as the framework clock. |
| `TomTestDatabase` | class | A database of the suite's own on MariaDB, PostgreSQL or SQLite, from the environment, skipped when no server answers, with tenant schemas. |
| `TomRecordingHttpClient` | class | An HTTP client answering from the test and keeping every request. |
| `TomRecordingHttpClientFactory` | class | Hands framework code the one recording client. |
| `tomJsonResponse` | function | A response carrying a body and a status code. |
| `TomTestTotp` | class | Second-factor codes for a secret at the framework clock's time. |
| `TomTestKeys` | class | The RSA pair and HMAC secret of the test process, generated once; a test configuration of them; development keys in a temporary folder. |
