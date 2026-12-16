import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart' as server;
import 'package:tom_core_test_support/tom_core_test_support.dart';

void main() {
  test('DB-01: the framework\'s in-memory doubles are named from the package, '
      'and are the framework\'s own classes', () async {
    final transport = TomMemoryMessageTransport();
    expect(transport, isA<server.TomMemoryMessageTransport>());
    expect(TomMemoryJobStore(), isA<server.TomJobStore>());
    expect(TomMemoryRateLimiter(), isA<server.TomRateLimiter>());
    expect(Tom2FAMemoryAttemptStore(), isA<server.Tom2FAAttemptStore>());
    expect(TomMemoryAuditSink(), isA<server.TomAuditSink>());
    expect(
      TomWebAuthnSoftwareAuthenticator,
      same(server.TomWebAuthnSoftwareAuthenticator),
    );
  });

  test('DB-02: a memory store works with the test clock installed', () async {
    final clock = TomTestClock(DateTime.utc(2026, 3, 1, 12)).install();
    final attempts = Tom2FAMemoryAttemptStore();
    final attempt = server.Tom2FAAttempt(
      fingerprint: 'f',
      username: 'u',
      challengeType: 'totp',
      notAfter: DateTime.utc(2026, 3, 1, 12, 5),
    );
    expect(await attempts.spend(attempt), isTrue);
    clock.advance(const Duration(minutes: 5));
    expect(await attempts.spend(attempt), isTrue, reason: 'pruned, lapsed');
  });
}
