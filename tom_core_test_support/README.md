# tom_core_test_support

Published on pub.dev as [`tom_core_test_support` 0.4.1](https://pub.dev/packages/tom_core_test_support).

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and published on pub.dev.
>
> **⚠️ Work in progress — unstable API.** The Tom Core packages are under active
> development and not yet stable. Their version numbers carry no promise about
> API maturity: they are publishing counters, not semver. The patch number is
> bumped on every change — **including breaking changes** — so a patch bump may
> break you. Expect the public surface to shift without notice. Not recommended
> for production use yet.

Test doubles for suites of code built on [Tom Core Kernel](../tom_core_kernel/README.md)
and [Tom Core Server](../tom_core_server/README.md): the framework's
controllable clock ready for a test, a database of the suite's own, an HTTP
client that answers from the test, second-factor codes at the clock's time,
and the framework's in-memory doubles — one import. tom_core's own suites use
it.

**A development dependency only.** Production code never imports it:
`test/not_in_production_test.dart` holds every package of tom_core and
tom_core_extensions to that. It has no Flutter in its closure.

## Overview

| Type | What it is |
| --- | --- |
| `TomTestClock` | The framework's `TomControllableClock` with test support on, set to the test's time and frozen there; `time` reads and sets it, `advance` moves it, it is callable as a `DateTime Function()`, and `install()` makes it `TomClock.current` for the test |
| `TomTestDatabase` | A database of the suite's own on MariaDB, PostgreSQL or SQLite: created and dropped by the suite, coordinates from the environment (defaults: the package's `docker-compose.test.yaml`), `skipReason()` when no server answers (with why Docker cannot start one, when it cannot), tenant schemas for a schema-per-tenant layout |
| `TomRecordingHttpClient` | A `package:http` client answering from the test's handler and keeping every request; `TomRecordingHttpClientFactory`, `tomJsonResponse` |
| `tomDockerStatus` · `tomDockerStatusSync` · `TomDockerStatus` | Re-exported from `tom_test_support`: whether a Docker suite can run, and otherwise the skip reason that says which — the docker CLI not found (the PATH searched, the usual places tried) or its daemon not answering (`docker info`'s error) |
| `TomTestTotp` | The code an authenticator shows for a secret at the framework clock's time, and the neighbouring steps' codes; `fixtureSecret` |
| `TomMemoryMessageTransport`, `TomWebAuthnSoftwareAuthenticator`, `TomMemoryJobStore`, `Tom2FAMemoryAttemptStore`, … | The framework's own in-memory doubles, re-exported |

## Installation

```yaml
dev_dependencies:
  tom_core_test_support: ^0.4.1
```

Dart SDK `^3.10.0`.

## Usage

```dart
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

final db = TomTestDatabase(datasourceName: 'my_app');

Future<void> main() async {
  initializeReflection(); // the suite's generated reflection seed

  test('a token expires on the clock', () {
    final clock = TomTestClock(DateTime.utc(2030, 1, 1)).install();
    // mint a token that lives 15 minutes ...
    clock.advance(const Duration(minutes: 16));
    // ... and it is refused as expired
  });

  test('a second factor at the clock\'s time', () {
    TomTestClock(DateTime.utc(2030, 1, 1)).install();
    const totp = TomTestTotp(TomTestTotp.fixtureSecret);
    // sign in with totp.code()
  });

  group('the repository', () {
    late TomDataSourceInfo info;
    setUpAll(() async => info = await db.register());
    // tests against info.datasource
  }, skip: await db.skipReason());
}
```

**The test database** reads `TOM_TEST_DB_ENGINE` (`mariadb`, `postgresql` or `sqlite` — a file of its own, no server),
`_HOST`, `_PORT`, `_USER`, `_PASSWORD` and `_NAME` — or the prefix a suite
names (`envPrefix`) — with the defaults of the package's
`docker-compose.test.yaml` (MariaDB on `127.0.0.1:3309`, `root` / `password`)
and `docker-compose.test.postgres.yaml` (PostgreSQL on `5439`):

```bash
docker compose -f docker-compose.test.yaml up -d
dart test --tags db
docker compose -f docker-compose.test.yaml down -v
```

The guide: [doc/test_support.md](doc/test_support.md).

## Dependencies

| Package | For |
| --- | --- |
| `tom_core_kernel` | The controllable clock, TOTP, the HTTP client factory contract, the kernel's in-memory doubles |
| `tom_core_server` | The data sources and SQL dialects of the test database, the server's in-memory doubles |
| `postgres` | Creating and dropping a suite database on PostgreSQL's maintenance database |
| `http` | The recording client |
| `test` | `addTearDown`, which drops what a suite created and puts the system clock back |
| `tom_test_support` | The Docker check, re-exported |

## Documentation

| Document | What it covers |
| --- | --- |
| [doc/test_support.md](doc/test_support.md) | The guide |
| [doc/api/api_summary_index.md](doc/api/api_summary_index.md) | The API summaries |
| [CHANGELOG.md](CHANGELOG.md) | What changed, by version |

## Tests

```bash
cd tom_core_test_support
dart test
```

The clock, the TOTP helper (against RFC 6238's vectors), the recording client,
the re-exported doubles, the test database without a server, and that no
production code imports the package. `dart test --tags db` adds the test
database against a server, which skips itself when none answers.

## Status

- **Version:** 0.4.1
