import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

void main() {
  group('TomTestTotp', () {
    test('TT-01: the RFC 6238 SHA-1 vectors at the test clock\'s time', () {
      // RFC 6238 appendix B: the secret "12345678901234567890", 8 digits.
      const totp = TomTestTotp('GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ', digits: 8);
      final clock = TomTestClock(
        DateTime.fromMillisecondsSinceEpoch(59 * 1000, isUtc: true),
      ).install();
      expect(totp.code(), '94287082');
      clock.time = DateTime.fromMillisecondsSinceEpoch(
        1111111109 * 1000,
        isUtc: true,
      );
      expect(totp.code(), '07081804');
      expect(
        totp.codeAt(
          DateTime.fromMillisecondsSinceEpoch(1234567890 * 1000, isUtc: true),
        ),
        '89005924',
      );
    });

    test('TT-02: moves with the clock, and gives the neighbouring steps', () {
      const totp = TomTestTotp(TomTestTotp.fixtureSecret);
      final clock = TomTestClock(DateTime.utc(2026, 3, 1, 10)).install();
      final now = totp.code();
      final next = totp.code(steps: 1);
      expect(now, hasLength(6));
      expect(TomTotp.codeFor(TomTestTotp.fixtureSecret), now);
      clock.advance(const Duration(seconds: 30));
      expect(totp.code(), next);
      expect(totp.code(steps: -1), now);
    });
  });
}
