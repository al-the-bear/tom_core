/// Demonstrates the clock file: [TomFileClockSettingStore] keeps a
/// [TomControllableClock]'s setting in a file, so every node of a test
/// installation that reads the file answers the same time.
///
/// This example covers:
/// - Two clocks over one clock file, as on two nodes
/// - A set on one node read by the other
/// - A reset removing the file
///
/// To run this file on its own:
/// ```bash
/// dart run --enable-asserts example/samples/clock/02_clock_file_example.dart
/// ```
library;

import 'dart:io';

import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_kernel/tom_core_kernel_io.dart';

import '../../sample_preamble.dart';

void run() {
  print('=== 02: Clock File Example ===\n');

  final dir = Directory.systemTemp.createTempSync('tom_clock_sample_');
  try {
    final path = '${dir.path}/clock.json';

    // =========================================================================
    // Example 1: Two nodes over one clock file
    // =========================================================================

    print('1. Two clocks reading one clock file:');
    TomControllableClock node() => TomControllableClock(
      store: TomFileClockSettingStore(path),
      enabled: true,
      refreshEvery: Duration.zero,
    );
    final a = node();
    final b = node();
    a.set(DateTime.utc(2032, 3, 4, 5), frozen: true);
    print('   node a set:  ${a.now()}');
    print('   node b read: ${b.now()}');
    assert(b.now() == DateTime.utc(2032, 3, 4, 5));
    print('   the file:    ${File(path).readAsStringSync()}');

    // =========================================================================
    // Example 2: Advancing on the other node
    // =========================================================================

    print('\n2. Node b advances; node a follows:');
    b.advance(const Duration(minutes: 90));
    print('   node a read: ${a.now()}');
    assert(a.now() == DateTime.utc(2032, 3, 4, 6, 30));

    // =========================================================================
    // Example 3: Reset removes the file
    // =========================================================================

    print('\n3. A reset removes the file:');
    a.reset();
    print('   file exists: ${File(path).existsSync()}');
    assert(!File(path).existsSync());
    assert(!b.isSet);
  } finally {
    dir.deleteSync(recursive: true);
  }

  print('\nClock file example completed successfully.');
}

void main() {
  prepareSampleProcess();
  run();
}
