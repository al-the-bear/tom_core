/// Test doubles for suites of Tom Framework kernel and server code.
///
/// - [TomTestClock] — the framework's controllable clock, set, frozen and
///   advanced by the test, installed as `TomClock.current`.
/// - [TomTestDatabase] — a database (schema) of the suite's own on MariaDB or
///   PostgreSQL, created and dropped by the suite, coordinates from the
///   environment, the suite skipped with a reason when no server answers, and
///   tenant schemas for a schema-per-tenant layout.
/// - [TomRecordingHttpClient] — answers from the test, keeps every request.
/// - [TomTestTotp] — second-factor codes from a fixture secret at the clock's
///   time.
/// - The framework's in-memory doubles (`TomMemoryMessageTransport`,
///   `TomWebAuthnSoftwareAuthenticator`, the memory stores), re-exported.
///
/// Taken as a development dependency: production code never imports it.
library;

export 'src/doubles.dart';
export 'src/recording_http_client.dart';
export 'src/test_clock.dart';
export 'src/test_database.dart';
export 'src/test_totp.dart';
