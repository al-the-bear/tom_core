/// The one fake clock: [TomTestClock].
library;

import 'package:test/test.dart' show addTearDown;
import 'package:tom_core_kernel/tom_core_kernel.dart';

/// The framework's controllable clock, ready for a test: test support on, the
/// setting in memory, set to [TomTestClock.new]'s time and frozen there unless
/// asked to run.
///
/// It is a [TomControllableClock], so a test moves it as a test installation
/// does — [set], [advance], [freeze], [resume], [reset] — and it never moves
/// back until a reset. [time] reads and sets it (a set freezes it there), and
/// the clock is callable, so it goes wherever a `DateTime Function()` clock is
/// taken:
///
/// ```dart
/// final clock = TomTestClock(DateTime.utc(2030, 1, 1));
/// final scheduler = TomScheduler(store: store, dispatcher: d, clock: clock);
/// clock.advance(const Duration(hours: 1));
/// ```
///
/// [install] makes it the framework's clock (`TomClock.current`) for the rest
/// of the test, so every framework read of the time — a token's expiry, a
/// lockout window, a cache lifetime — moves with it.
class TomTestClock extends TomControllableClock {
  /// A test clock at [at] (default: the actual time), frozen unless
  /// [frozen] is `false`.
  TomTestClock([DateTime? at, bool frozen = true]) : super(enabled: true) {
    set(at ?? TomClock.system.now(), frozen: frozen);
  }

  /// The time the clock answers.
  DateTime get time => now();

  /// Sets the clock to [at] and freezes it there — later than the time it
  /// answers, or after a [reset].
  set time(DateTime at) => set(at, frozen: true);

  /// The clock as a `DateTime Function()`: what it answers now.
  DateTime call() => now();

  /// Makes this clock `TomClock.current` for the rest of the test, and puts
  /// the system clock back when the test (or the group, from `setUpAll`)
  /// ends. Returns the clock.
  TomTestClock install() {
    TomClock.current = this;
    addTearDown(TomClock.reset);
    return this;
  }
}
