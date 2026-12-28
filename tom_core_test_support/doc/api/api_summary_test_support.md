# Tom Core Test Support API Reference: Test Support Module

Test doubles for suites of code built on tom_core_kernel and tom_core_server.

For how a suite uses them, see [test_support.md](../test_support.md).

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomTestClock](#tomtestclock)
  - [TomTestDatabase](#tomtestdatabase)
  - [TomRecordingHttpClient](#tomrecordinghttpclient)
  - [TomRecordingHttpClientFactory](#tomrecordinghttpclientfactory)
  - [TomTestTotp](#tomtesttotp)
  - [TomTestKeys](#tomtestkeys)
- [Global Functions and Constants](#global-functions-and-constants)
- [Re-exported doubles](#re-exported-doubles)

## Overview

Sources: `lib/src/test_clock.dart`, `lib/src/test_database.dart`,
`lib/src/recording_http_client.dart`, `lib/src/test_totp.dart`,
`lib/src/test_keys.dart`, `lib/src/doubles.dart`.

## Class Hierarchy

```text
TomControllableClock            (tom_core_kernel)
    └── TomTestClock            (extends)
BaseClient                      (package:http)
    └── TomRecordingHttpClient  (extends)
TomHttpClientAbstractFactory    (tom_core_kernel)
    └── TomRecordingHttpClientFactory (implements)
TomTestDatabase                 (standalone)
TomTestTotp                     (standalone)
TomTestKeys                     (abstract final, static members only)
```

## Classes

### TomTestClock

tom_core_kernel's `TomControllableClock` with test support on and its setting
in memory, set to the test's time.

- **Extends:** `TomControllableClock`

#### Constructors

```dart
TomTestClock([DateTime? at, bool frozen = true])
```

*(the actual time when `at` is omitted; frozen unless `frozen` is `false`)*

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `time` | `DateTime` | *(getter / setter)* The time the clock answers; setting it sets the clock there, frozen — forward only, or after `reset`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `call` | `DateTime call()` | The time the clock answers: the clock as a `DateTime Function()`. |
| `install` | `TomTestClock install()` | Makes the clock `TomClock.current` for the rest of the test (or group) and puts the system clock back when it ends; returns the clock. |

`set`, `advance`, `freeze`, `resume`, `reset`, `now`, `setting` and `isSet`
are `TomControllableClock`'s.

### TomTestDatabase

A database for one suite on MariaDB, PostgreSQL or SQLite, created by the suite
and dropped when the group that created it ends. On SQLite it is a file of the
system's temporary directory, needing no server.

#### Constructors

```dart
TomTestDatabase({
  required String datasourceName,
  String envPrefix = 'TOM_TEST_DB',
  String? baseName,
  String defaultHost = '127.0.0.1',
  int defaultMariaDbPort = 3309,
  int defaultPostgresPort = 5439,
  Duration staleAfter = const Duration(hours: 12),
  String defaultEngine = 'mariadb',
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasourceName` | `String` | The data source name `register` registers. |
| `envPrefix` | `String` | The prefix of the environment variables the coordinates are read from. |
| `defaultHost` | `String` | What an unset `<prefix>_HOST` falls back to. |
| `defaultMariaDbPort` | `int` | What an unset `<prefix>_PORT` falls back to on MariaDB. |
| `defaultPostgresPort` | `int` | What an unset `<prefix>_PORT` falls back to on PostgreSQL. |
| `staleAfter` | `Duration` | How old a leftover suite database has to be before `provision` drops it. |
| `defaultEngine` | `String` | What an unset `<prefix>_ENGINE` falls back to: `mariadb`, or `sqlite` for a suite that runs on SQLite without being told. |
| `engine` | `String` | *(getter)* `mariadb`, `postgresql` or `sqlite` (`<prefix>_ENGINE`, default `defaultEngine`). |
| `isPostgres` | `bool` | *(getter)* Whether the database is PostgreSQL. |
| `isSqlite` | `bool` | *(getter)* Whether the database is a SQLite file. |
| `sqliteFile` | `String` | The suite's database file on SQLite: `databaseName.sqlite` in the system's temporary directory. |
| `host` | `String` | *(getter)* `<prefix>_HOST`. |
| `port` | `int` | *(getter)* `<prefix>_PORT`. |
| `username` | `String` | *(getter)* `<prefix>_USER`, `root` or `postgres`. |
| `password` | `String` | *(getter)* `<prefix>_PASSWORD`, `password`. |
| `baseDatabaseName` | `String` | *(getter)* `<prefix>_NAME`, else `baseName`, else `datasourceName`. |
| `databaseName` | `String` | The suite's own database: `<base>_<minutes since epoch>_<6 hex>`. |
| `datasourceConfig` | `Map<String, dynamic>` | *(getter)* The configuration map `TomDataSourceInfo.initializeDatasourceInfo` takes. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `isReachable` | `Future<bool> isReachable()` | Whether anything listens at `host`:`port` (a two-second TCP probe); always `true` on SQLite. |
| `skipReason` | `Future<String?> skipReason()` | `null` when a server answers; otherwise which server was looked for and how to start one. |
| `twoPhaseSkipReason` | `Future<String?> twoPhaseSkipReason()` | Why two-phase suites cannot run (PostgreSQL without prepared transactions, SQLite), or `null`. |
| `register` | `Future<TomDataSourceInfo> register()` | Provisions the database, registers `datasourceName` over it, opens the connection. |
| `provision` | `Future<void> provision()` | Creates the database, drops it (with its tenant schemas) when the group ends; sweeps stale ones. On SQLite the driver creates the file; it and its journal files are removed when the group ends. |
| `tenantSchemaName` | `String tenantSchemaName(String tenant)` | `<databaseName>_t_<tenant>` on MariaDB, `t_<tenant>` on PostgreSQL; on SQLite, which has one schema per file, `UnsupportedError` — as `dropSchema`, `createDatabase` and `dropDatabase`. |
| `createTenantSchema` | `Future<String> createTenantSchema(TomDataSource datasource, String tenant)` | Creates the tenant's schema, dropped with the suite's database; returns its name. |
| `dropSchema` | `Future<void> dropSchema(TomDataSource datasource, String name)` | Drops a schema. |
| `createDatabase` | `Future<void> createDatabase(TomDataSource datasource, String name)` | Creates a database beside the suite's. |
| `dropDatabase` | `Future<void> dropDatabase(TomDataSource datasource, String name)` | Drops one. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `execute` | `static Future<void> execute(TomDataSource datasource, String sql)` | Runs canonical DDL as the statements the database runs to the same effect. |

### TomRecordingHttpClient

A `package:http` client answering from the test and keeping every request.

- **Extends:** `BaseClient`

#### Constructors

```dart
TomRecordingHttpClient(Future<StreamedResponse> Function(BaseRequest request) handler)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `handler` | `Future<StreamedResponse> Function(BaseRequest)` | Answers a request. |
| `lastRequest` | `BaseRequest?` | The last request sent, `null` before the first. |
| `requests` | `List<BaseRequest>` | Every request, in order. |
| `onSend` | `void Function()?` | Called after each request is recorded. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `send` | `Future<StreamedResponse> send(BaseRequest request)` | *(override)* Records the request and answers it from `handler`. |

### TomRecordingHttpClientFactory

Hands framework code the one recording client.

- **Implements:** `TomHttpClientAbstractFactory`

#### Constructors

```dart
TomRecordingHttpClientFactory(TomRecordingHttpClient client)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `client` | `TomRecordingHttpClient` | The client every `getClient` answers. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `getClient` | `TomRecordingHttpClient getClient()` | *(override)* The client. |

### TomTestTotp

Second-factor codes for a secret at the framework clock's time.

#### Constructors

```dart
const TomTestTotp(String secret, {int digits = TomTotp.defaultDigits, Duration period = TomTotp.defaultPeriod})
```

*(the kernel's `TomTotp` defaults: 6 digits, a 30-second step)*

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `fixtureSecret` | `String` | `JBSWY3DPEHPK3PXP`, a fixed base32 secret for fixtures. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `secret` | `String` | The shared secret, base32. |
| `digits` | `int` | The number of digits of a code. |
| `period` | `Duration` | The time step. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `code` | `String code({int steps = 0})` | The code for the clock's step, moved by `steps`. |
| `codeAt` | `String codeAt(DateTime at)` | The code for the step `at` falls in. |

### TomTestKeys

The keys of the test process: an RSA pair (2048 bits) and an HMAC secret,
generated on first use and kept for the rest of the process, so tokens a suite
mints in one test verify in the next. A test that needs fixed keys uses these,
not tom_crypto's development keys (`TomDevelopmentKeys`), which belong to the
user's machine and are refused outside development.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `rsaPrivateKey` | `RSAPrivateKey` | The RSA private key of the test process. |
| `rsaPublicKey` | `RSAPublicKey` | The public key of `rsaPrivateKey`. |
| `rsaPrivateKeyPem` | `String` | *(getter)* `rsaPrivateKey` as PEM (PKCS #1, `RSA PRIVATE KEY`), which OpenSSL and BoringSSL read. |
| `rsaPublicKeyPem` | `String` | *(getter)* `rsaPublicKey` as PEM (PKCS #1, `RSA PUBLIC KEY`). |
| `hmacSecret` | `String` | An HMAC secret of the test process: 32 random bytes, hex. |
| `hmacKey` | `SecretKey` | *(getter)* `hmacSecret` as a signing key. |
| `configuration` | `TomJwtConfiguration` | *(getter)* A configuration of these keys (HS256): not a development configuration, so it signs, encrypts and decrypts in every runtime. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `useTemporaryDevelopmentKeys` | `static void useTemporaryDevelopmentKeys()` | Points tom_crypto's development keys at a temporary folder for the tests of the calling file (or group), so a test that reaches a development fallback never writes into the user's `~/.tom/dev_keys`. Call it at the top of `main` or of a group. |

## Global Functions and Constants

| Name | Signature | Description |
| --- | --- | --- |
| `tomJsonResponse` | `StreamedResponse tomJsonResponse(BaseRequest request, String body, {int statusCode = 200})` | A response to `request` carrying `body` (UTF-8). |

## Re-exported doubles

From tom_core_kernel: `TomInMemoryLogReplayStore`, `TomMemoryClockSettingStore`,
`TomMemoryFileTransferClient`, `TomMemoryJobStore`, `TomMemoryLeaseLock`,
`TomMemoryLocalStoreEngine`, `TomMemoryResourceSource`, `TomMemorySyncServer`.

From tom_core_server: `Tom2FAMemoryAttemptStore`, `Tom2FAMemorySendLimiter`,
`TomInMemorySpanExporter`, `TomMemory2FAEnrolmentStore`,
`TomMemory2FAGraceStore`, `TomMemoryApiKeyStore`, `TomMemoryAuditAnchorStore`,
`TomMemoryAuditQuestionStore`, `TomMemoryAuditSink`,
`TomMemoryAuditTrailSource`, `TomMemoryBlobLedger`, `TomMemoryBlobStore`,
`TomMemoryBlobStoreBackend`, `TomMemoryDataKeyStore`, `TomMemoryDbMigrator`,
`TomMemoryDecisionLog`, `TomMemoryDeliveryReportStore`,
`TomMemoryExportRegister`, `TomMemoryExportStore`,
`TomMemoryExternalIdentityStore`, `TomMemoryIdempotencyStore`,
`TomMemoryInbox`, `TomMemoryInvalidationLog`, `TomMemoryMessageTransport`,
`TomMemoryOAuthTokenStore`, `TomMemoryPasskeyChallengeStore`,
`TomMemoryRateLimiter`, `TomMemorySagaStore`, `TomMemoryScimStore`,
`TomMemorySubjectKeyStore`, `TomMemorySuppressionList`,
`TomMemoryTenantRegistry`, `TomMemoryTotpStepStore`,
`TomOAuthMemoryStateStore`, `TomWebAuthnSoftwareAuthenticator`.
