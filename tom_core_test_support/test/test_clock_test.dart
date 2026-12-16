import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

void main() {
  group('TomTestClock', () {
    test('TC-01: starts frozen at its time, and is a controllable clock', () {
      final clock = TomTestClock(DateTime.utc(2026, 3, 1, 10));
      expect(clock, isA<TomControllableClock>());
      expect(clock.enabled, isTrue);
      expect(clock.time, DateTime.utc(2026, 3, 1, 10));
      expect(clock.setting!.frozen, isTrue);
    });

    test('TC-02: may start before the actual time', () {
      final clock = TomTestClock(DateTime.utc(2001));
      expect(clock.now(), DateTime.utc(2001));
    });

    test('TC-03: time sets it frozen, forward only; advance moves it', () {
      final clock = TomTestClock(DateTime.utc(2026, 3, 1));
      clock.time = DateTime.utc(2026, 3, 2);
      expect(clock.time, DateTime.utc(2026, 3, 2));
      clock.advance(const Duration(hours: 3));
      expect(clock.time, DateTime.utc(2026, 3, 2, 3));
      expect(
        () => clock.time = DateTime.utc(2026, 3, 1),
        throwsA(
          isA<TomClockException>().having(
            (e) => e.key,
            'key',
            'clock.error.backwards',
          ),
        ),
      );
    });

    test('TC-04: is callable, as a DateTime Function() clock', () {
      final clock = TomTestClock(DateTime.utc(2026, 3, 1));
      final DateTime Function() asFunction = clock.call;
      clock.advance(const Duration(minutes: 5));
      expect(asFunction(), DateTime.utc(2026, 3, 1, 0, 5));
    });

    test('TC-05: running when asked', () async {
      final clock = TomTestClock(DateTime.utc(2026, 3, 1), false);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(clock.now().isAfter(DateTime.utc(2026, 3, 1)), isTrue);
    });

    group('install', () {
      test('TC-06: makes it the framework clock for the test', () {
        final clock = TomTestClock(DateTime.utc(2030)).install();
        expect(TomClock.current, same(clock));
        expect(tomNow(), DateTime.utc(2030));
        clock.advance(const Duration(days: 1));
        expect(tomNow(), DateTime.utc(2030, 1, 2));
      });

      test('TC-07: and puts the system clock back after it', () {
        expect(TomClock.current, same(TomClock.system));
      });
    });
  });
}
