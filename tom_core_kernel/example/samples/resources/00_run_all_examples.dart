/// Runner for all resources examples.
///
/// Execute this file to run all resources module examples:
/// ```
/// dart run --enable-asserts example/samples/resources/00_run_all_examples.dart
/// ```
///
/// Or run all samples together:
/// ```bash
/// dart run --enable-asserts example/run_all_samples.dart
/// ```
library;

import '../../sample_bootstrap.dart';

import '01_resource_provider_example.dart' as resource_provider;
import '02_config_resource_provider_example.dart' as config_provider;
import '03_resource_fallback_example.dart' as resource_fallback;
import '04_app_singleton_example.dart' as app_singleton;
import '05_resource_revision_example.dart' as resource_revision;
import '06_scoped_texts_example.dart' as scoped_texts;
import '07_text_language_example.dart' as text_language;
import '08_resource_hierarchy_example.dart' as resource_hierarchy;

/// Standalone entry point for running resources examples.
Future<void> main() async {
  bootstrapSamples();
  await run();
}

/// Run all resources examples.
/// Called from run_all_samples.dart or can be run standalone via main().
Future<void> run() async {
  sampleGroupHeader('Resources');

  resource_provider.run();
  config_provider.run();
  resource_fallback.run();
  app_singleton.run();
  resource_revision.run();
  scoped_texts.run();
  text_language.run();
  await resource_hierarchy.run();

  sampleGroupFooter('Resources');
}
