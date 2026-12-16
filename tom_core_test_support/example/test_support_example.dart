/// The test doubles outside a test: the clock, a TOTP code at the clock's
/// time, and the recording HTTP client. In a suite, `TomTestClock.install()`
/// makes the clock the framework's for the test and puts the system clock
/// back after it; here the example does both by hand.
///
/// ```bash
/// dart run example/test_support_example.dart
/// ```
library;

import 'package:http/http.dart' as http;
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

Future<void> main() async {
  // The clock: frozen at the fixture's date, the framework's clock.
  final clock = TomTestClock(DateTime.utc(2030, 1, 1, 9));
  TomClock.current = clock;
  try {
    print('framework time: ${tomNow()}');
    clock.advance(const Duration(days: 1));
    _check(tomNow() == DateTime.utc(2030, 1, 2, 9), 'the clock advanced');

    // A second-factor code at the clock's time, and the next step's.
    const totp = TomTestTotp(TomTestTotp.fixtureSecret);
    final code = totp.code();
    print('TOTP code now: $code, next: ${totp.code(steps: 1)}');
    clock.advance(const Duration(seconds: 30));
    _check(totp.code(steps: -1) == code, 'the previous step\'s code');

    // An HTTP client that answers from the test and keeps every request.
    final client = TomRecordingHttpClient(
      (request) async => tomJsonResponse(request, '{"ok":true}'),
    );
    final response = await client.get(Uri.parse('http://example/ping'));
    print('answered ${response.statusCode} to ${client.lastRequest!.url}');
    _check(client.requests.length == 1, 'one request recorded');
    _check(client is http.BaseClient, 'a package:http client');

    // The framework's in-memory doubles, from the same import.
    final transport = TomMemoryMessageTransport();
    print('in-memory transport: ${transport.runtimeType}');
  } finally {
    TomClock.reset();
  }
  print('test support example completed successfully.');
}

void _check(bool condition, String what) {
  if (!condition) throw StateError('failed: $what');
}
