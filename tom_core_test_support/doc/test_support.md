# Test Support

Test doubles for suites of code built on tom_core_kernel and tom_core_server,
taken as a development dependency. tom_core's own suites use them; an
application's suites take the same ones.

## Table of Contents

- [Overview](#overview)
- [The test clock](#the-test-clock)
- [The test database](#the-test-database)
  - [Where the server is](#where-the-server-is)
  - [SQLite](#sqlite)
  - [Tenant schemas](#tenant-schemas)
- [The recording HTTP client](#the-recording-http-client)
- [Second-factor codes](#second-factor-codes)
- [The framework's in-memory doubles](#the-frameworks-in-memory-doubles)
- [Verification](#verification)
- [Dependencies](#dependencies)

## Overview

| Type | Kind | Purpose |
| --- | --- | --- |
| `TomTestClock` | class | The framework's controllable clock, ready for a test. |
| `TomTestDatabase` | class | A database of the suite's own on MariaDB, PostgreSQL or SQLite. |
| `TomRecordingHttpClient` | class | An HTTP client answering from the test, keeping every request. |
| `TomRecordingHttpClientFactory` | class | Hands framework code the one recording client. |
| `tomJsonResponse` | function | The response a handler answers with. |
| `TomTestTotp` | class | Second-factor codes at the framework clock's time. |

The library also re-exports the framework's in-memory doubles; see
[The framework's in-memory doubles](#the-frameworks-in-memory-doubles).

## The test clock

`TomTestClock` is tom_core_kernel's `TomControllableClock` — the clock a test
installation moves — with test support on and its setting in memory, set to
the time the test names and frozen there:

```dart
final clock = TomTestClock(DateTime.utc(2026, 3, 1, 10)).install();
clock.advance(const Duration(minutes: 16));
clock.time = DateTime.utc(2026, 3, 2); // set, frozen; forward only
```

- `install()` makes it `TomClock.current` for the rest of the test (or of the
  group, from a `setUpAll`) and puts the system clock back when it ends. Every
  framework read of "what time is it" then follows it: a token's issue and
  expiry, a lockout window, a cache lifetime, the scheduler's windows.
- It is callable, so it also goes wherever a component takes a
  `DateTime Function()` clock: `TomScheduler(clock: clock, …)`.
- `time` reads it, and setting `time` sets it frozen. Like every
  `TomControllableClock` it does not move back until `reset()`; the first time
  it is set — the constructor — may name any time, a past fixture date too.
- `TomTestClock(at, false)` runs on from `at` instead of standing still.

## The test database

`TomTestDatabase(datasourceName: …)` is a database for one suite. Its name,
`databaseName`, is `<base>_<minutes since epoch>_<6 hex digits>`: unique to the
instance, so no two suite files — each runs in an isolate of its own — and no
two runs share one, and one suite truncating its tables never lands in the
middle of another's assertions.

```dart
final db = TomTestDatabase(datasourceName: 'my_app');

Future<void> main() async {
  initializeReflection();
  group('the repository', () {
    late TomDataSourceInfo info;
    setUpAll(() async => info = await db.register());
    test('saves a row', () async { /* against info.datasource */ });
  }, skip: await db.skipReason());
}
```

- `register()` provisions the database, registers `datasourceName` over it and
  opens the connection. The data source driver is found by reflection, so the
  suite calls its generated `initializeReflection()` first.
- `provision()` creates the database and drops it when the group that called
  it ends; it also sweeps databases of the same base a killed run left behind,
  once they are older than `staleAfter` (twelve hours).
- `skipReason()` answers `null` when a server listens at the coordinates, and
  otherwise says which server it looked for and how to start one — the
  group's `skip:`, so a run on a machine without a database stays green. When
  Docker cannot start one either, the reason says why: `docker CLI not found
  (PATH=...)` or `the docker daemon does not answer (...)` (the Docker check
  re-exported from `tom_test_support`, `tomDockerStatus`).
- `twoPhaseSkipReason()` says why two-phase (XA) suites cannot run — a
  PostgreSQL server that allows no prepared transactions.
- `TomTestDatabase.execute(datasource, sql)` runs DDL written in the
  framework's canonical form (MariaDB's spelling) as the statements the
  database at hand runs to the same effect, so one fixture declaration serves
  both databases.

### Where the server is

The coordinates are read from the environment under `envPrefix` (default
`TOM_TEST_DB`):

| Variable | Default |
| --- | --- |
| `<prefix>_ENGINE` | `defaultEngine` — `mariadb` unless the suite says otherwise (or `postgresql`, `sqlite`) |
| `<prefix>_HOST` | `127.0.0.1` (`defaultHost`) |
| `<prefix>_PORT` | `3309` for MariaDB, `5439` for PostgreSQL (`defaultMariaDbPort`, `defaultPostgresPort`) |
| `<prefix>_USER` | `root`, or `postgres` |
| `<prefix>_PASSWORD` | `password` |
| `<prefix>_NAME` | the base name of suite databases: `baseName`, else `datasourceName` |

The defaults are those of the package's `docker-compose.test.yaml` (MariaDB)
and `docker-compose.test.postgres.yaml` (PostgreSQL, prepared transactions
allowed). tom_core_server's own suites read `TOM_CORE_SERVER_TEST_DB_*`, with
the same defaults.

### SQLite

With the engine `sqlite` the suite's database is the file `sqliteFile` —
`<databaseName>.sqlite` in the system's temporary directory — which the driver
creates when `register` opens it, and which is removed with its journal files
when the group ends. No server is looked for: `skipReason()` answers `null`.
The SQLite driver is the package `tom_core_datasource_sqlite`'s; a suite on
SQLite imports it, so its reflection seed holds the driver. One file holds one
schema, so tenant schemas and databases are not available
(`UnsupportedError`), and `twoPhaseSkipReason()` says SQLite has no two-phase
commit. A suite that always runs on SQLite passes `defaultEngine: 'sqlite'`.

### Tenant schemas

For a schema-per-tenant layout, `createTenantSchema(datasource, tenant)`
creates a tenant's schema and answers its name, `tenantSchemaName(tenant)`:

- on MariaDB, where a schema is a database, `<databaseName>_t_<tenant>`
  beside the suite's database, dropped with it;
- on PostgreSQL, `t_<tenant>` inside the suite's database, gone with it.

Several tenants per suite are as many calls. `dropSchema` drops one early;
`createDatabase` / `dropDatabase` make and drop a database beside the suite's,
for tenants isolated by database.

## The recording HTTP client

`TomRecordingHttpClient(handler)` is a `package:http` client that answers every
request from the test's handler and keeps it: `requests` in order,
`lastRequest`, and `onSend` after each — for an exchange the caller does not
await. `tomJsonResponse(request, body, statusCode: …)` builds the answer.
`TomRecordingHttpClientFactory(client)` hands it to framework code that takes
a `TomHttpClientAbstractFactory`.

```dart
final client = TomRecordingHttpClient(
  (request) async => tomJsonResponse(request, '{"ok":true}'),
);
```

## Second-factor codes

`TomTestTotp(secret)` computes the code an authenticator shows for `secret`
(base32) at the framework clock's time — a `TomTestClock` once installed:
`code()`, `code(steps: -1)` and `code(steps: 1)` for the neighbouring steps,
`codeAt(time)`. `TomTestTotp.fixtureSecret` is a fixed secret for fixtures.
Digits and period follow the enrolment (`TomTotp`'s defaults: 6, 30 s).

## The framework's in-memory doubles

The library re-exports the framework's own in-memory implementations, so a
suite takes them from the same import; each is the framework's class, not a
copy:

- tom_core_kernel: `TomInMemoryLogReplayStore`, `TomMemoryClockSettingStore`,
  `TomMemoryFileTransferClient`, `TomMemoryJobStore`, `TomMemoryLeaseLock`,
  `TomMemoryLocalStoreEngine`, `TomMemoryResourceSource`,
  `TomMemorySyncServer`;
- tom_core_server: `TomMemoryMessageTransport`,
  `TomWebAuthnSoftwareAuthenticator`, `Tom2FAMemoryAttemptStore`,
  `Tom2FAMemorySendLimiter`, `TomMemory2FAEnrolmentStore`,
  `TomMemory2FAGraceStore`, `TomMemoryTotpStepStore`,
  `TomMemoryPasskeyChallengeStore`, `TomMemoryApiKeyStore`,
  `TomMemoryExternalIdentityStore`, `TomMemoryOAuthTokenStore`,
  `TomOAuthMemoryStateStore`, `TomMemoryScimStore`, `TomMemoryRateLimiter`,
  `TomMemoryIdempotencyStore`, `TomMemoryAuditSink`,
  `TomMemoryAuditAnchorStore`, `TomMemoryAuditQuestionStore`,
  `TomMemoryAuditTrailSource`, `TomMemoryInbox`, `TomMemoryInvalidationLog`,
  `TomMemorySuppressionList`, `TomMemoryDeliveryReportStore`,
  `TomMemoryBlobStore`, `TomMemoryBlobStoreBackend`, `TomMemoryBlobLedger`,
  `TomMemoryExportStore`, `TomMemoryExportRegister`, `TomMemoryDataKeyStore`,
  `TomMemorySubjectKeyStore`, `TomMemoryDbMigrator`, `TomMemoryDecisionLog`,
  `TomMemorySagaStore`, `TomMemoryTenantRegistry`, `TomInMemorySpanExporter`.

## Verification

`test/test_clock_test.dart` covers the test clock (TC-01 to TC-07: frozen at
its time, a past date, `time`, callable, running, `install` and the system
clock put back). `test/test_totp_test.dart` checks RFC 6238's SHA-1 vectors at
the clock's time and the neighbouring steps (TT-01, TT-02).
`test/recording_http_client_test.dart` covers the client and its factory
(HC-01, HC-02). `test/doubles_test.dart` holds the re-exports to the
framework's own classes (DB-01, DB-02). `test/test_database_test.dart` covers
the coordinates, the database names, the skip reason and the tenant schema
names without a server (TD-01 to TD-04), SQLite's file, configuration and
refusals (TD-07), and with one (tagged `db`, skipped
when none answers) the suite's database with two tenant schemas and that they
are gone when the group ended (TD-05, TD-06). `test/not_in_production_test.dart`
holds every package of tom_core and tom_core_extensions to taking the package
as a development dependency only (NP-01, NP-02). `example/test_support_example.dart`
runs the clock, a TOTP code and the client; `test/example_test.dart` runs it.

## Dependencies

| Dependency | Kind | Imported by | For |
| --- | --- | --- | --- |
| `dart:convert` | dart | `recording_http_client.dart` | `utf8`, a response body's bytes |
| `dart:io` | dart | `test_database.dart` | `Platform.environment`, the coordinates; `Socket`, the reachability probe |
| `dart:math` | dart | `test_database.dart` | `Random`, a database name's suffix |
| `http` | package | `recording_http_client.dart` | `BaseClient`, `BaseRequest`, `StreamedResponse` |
| `postgres` | package | `test_database.dart` | The connection to PostgreSQL's maintenance database that creates and drops a suite database |
| `test` | package | `test_clock.dart`, `test_database.dart` | `addTearDown` |
| `tom_core_kernel` | package | `doubles.dart`, `recording_http_client.dart`, `test_clock.dart`, `test_totp.dart` | `TomControllableClock`, `TomClock`, `TomTotp`, `TomHttpClientAbstractFactory`, the kernel's in-memory doubles |
| `tom_core_server` | package | `doubles.dart`, `test_database.dart` | `TomDataSource`, `TomDataSourceInfo`, `MySQLConnection`, the server's in-memory doubles |
