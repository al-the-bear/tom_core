/// Demonstrates the framework's clock: `TomClock.current`, the
/// [TomControllableClock] a test installation sets, freezes and advances, and
/// [TomScheduler.runDue], which runs the jobs a move of the clock made due.
///
/// This example covers:
/// - `TomClock.current` (`tomNow()`) and `TomClock.system` (`tomSystemNow()`)
/// - Setting the clock frozen and running, advancing it, freezing it
/// - Why the clock never moves back between resets
/// - A clock without test support: the actual time, and no set
/// - A scheduled job falling due when the clock is advanced
///
/// To run this file on its own:
/// ```bash
/// dart run --enable-asserts example/samples/clock/01_controllable_clock_example.dart
/// ```
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../../sample_preamble.dart';

class _Report extends TomCommand {
  _Report(this.ran, this.window);
  final List<DateTime> ran;
  final DateTime window;

  @override
  Future<Object?> execute() async {
    ran.add(window);
    return null;
  }
}

Future<void> run() async {
  print('=== 01: Controllable Clock Example ===\n');

  // ===========================================================================
  // Example 1: The framework clock is the system clock by default
  // ===========================================================================

  print('1. TomClock.current is the system clock by default:');
  final isSystem = identical(TomClock.current, TomClock.system);
  print('   current is system: $isSystem');
  assert(isSystem);
  assert(tomNow().isUtc);

  // ===========================================================================
  // Example 2: Set, advance, freeze
  // ===========================================================================

  print('\n2. A controllable clock, set frozen and advanced:');
  final clock = TomControllableClock(enabled: true);
  TomClock.current = clock;
  try {
    clock.set(DateTime.utc(2030, 1, 1, 9), frozen: true);
    print('   set:      ${tomNow()}');
    assert(tomNow() == DateTime.utc(2030, 1, 1, 9));

    clock.advance(const Duration(days: 1, hours: 2));
    print('   advanced: ${tomNow()}');
    assert(tomNow() == DateTime.utc(2030, 1, 2, 11));

    // Real time passing still reads the system clock.
    final real = tomSystemNow();
    assert(real.year != 2030 || real.month != 1);

    // ===========================================================================
    // Example 3: Never back between resets
    // ===========================================================================

    print(
      '\n3. The clock does not move back; reset returns to the actual time:',
    );
    try {
      clock.set(DateTime.utc(2030, 1, 1));
      assert(false, 'a setting before the current time is refused');
    } on TomClockException catch (e) {
      print('   refused: ${e.key}');
      assert(e.key == 'clock.error.backwards');
    }
    clock.reset();
    assert(!clock.isSet);
    print('   after reset, set: ${clock.isSet}');

    // ===========================================================================
    // Example 4: A due job moves with the clock
    // ===========================================================================

    print('\n4. A scheduled job falls due when the clock is advanced:');
    clock.set(DateTime.utc(2030, 6, 1, 8, 30), frozen: true);
    final ran = <DateTime>[];
    final scheduler =
        TomScheduler(
          store: TomMemoryJobStore(),
          dispatcher: const TomInlineJobDispatcher(),
          onAlert: (_) {},
        )..register(
          TomJobDefinition(
            name: 'hourly-report',
            schedule: TomIntervalSchedule(const Duration(hours: 1)),
            body: (run) => _Report(ran, run.scheduledFor),
          ),
        );
    try {
      final before = await scheduler.runDue();
      print('   due before the advance: ${before.length}');
      assert(before.isEmpty);

      clock.advance(const Duration(hours: 1));
      final runs = await scheduler.runDue();
      for (final run in runs) {
        print(
          '   ran ${run.jobName} for ${run.scheduledFor}: ${run.state.name}',
        );
      }
      assert(runs.length == 1);
      assert(runs.single.state == TomJobRunState.succeeded);
      assert(ran.single == DateTime.utc(2030, 6, 1, 9));
    } finally {
      await scheduler.close();
    }
  } finally {
    TomClock.reset();
  }

  // ===========================================================================
  // Example 5: Without test support
  // ===========================================================================

  print('\n5. A clock whose installation does not enable test support:');
  final production = TomControllableClock();
  try {
    production.set(DateTime.utc(2040));
    assert(false, 'set is refused without test support');
  } on TomClockException catch (e) {
    print('   refused: ${e.key}');
    assert(e.key == 'clock.error.not_enabled');
  }

  print('\nControllable clock example completed successfully.');
}

void main() async {
  prepareSampleProcess();
  await run();
}
