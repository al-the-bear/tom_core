/// Runner for all clock examples.
///
/// Execute this file to run all clock module examples:
/// ```
/// dart run --enable-asserts example/samples/clock/00_run_all_examples.dart
/// ```
///
/// Or run all samples together:
/// ```bash
/// dart run --enable-asserts example/run_all_samples.dart
/// ```
library;

import '../../sample_bootstrap.dart';

import '01_controllable_clock_example.dart' as controllable_clock;
import '02_clock_file_example.dart' as clock_file;

/// Standalone entry point for running clock examples.
Future<void> main() async {
  bootstrapSamples();
  await run();
}

/// Run all clock examples.
/// Called from run_all_samples.dart or can be run standalone via main().
Future<void> run() async {
  sampleGroupHeader('Clock');

  await controllable_clock.run();
  clock_file.run();

  sampleGroupFooter('Clock');
}
