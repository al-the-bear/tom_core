/// Demonstrates the configuration-resolution side of the JSON module:
/// environment-variable substitution and key-name-driven node discovery.
///
/// This example covers:
/// - Environment variable expansion with defaults (substituteEnvVars)
/// - Key-name-driven traversal that discovers keys by name (traverseAndCreate)
///
/// References between parts of a configuration (`@ref:`, the `...` spread,
/// files and layers) are the resource hierarchy's
/// (`samples/resources/08_resource_hierarchy_example.dart`). Rendering the
/// result onto the wire is a separate concern — see
/// `04_json_serialization_example.dart`.
///
/// To run this file on its own:
/// ```bash
/// dart run --enable-asserts example/samples/json/03_json_config_resolution_example.dart
/// ```
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../../sample_preamble.dart';

void run() {
  print('=== 03: JSON Config Resolution Example ===\n');

  // ===========================================================================
  // Example 1: Environment variable substitution (with defaults)
  // ===========================================================================

  print('1. Environment variable substitution:');

  final envConfig = <String, dynamic>{
    'database': <String, dynamic>{
      'host': r'${DB_HOST:localhost}',
      'port': r'${DB_PORT:5432}',
    },
    'endpoints': <String>[r'${BASE_URL}/api', r'${BASE_URL}/health'],
    'missing': r'${NOT_SET}',
  };

  final environment = <String, String>{
    'DB_HOST': 'production.db.com',
    // DB_PORT deliberately absent -> default (5432) is used.
    'BASE_URL': 'https://api.example.com',
    // NOT_SET absent and no default -> placeholder left unchanged.
  };

  substituteEnvVars(envConfig, environment);

  final resolvedHost =
      (envConfig['database'] as Map<String, dynamic>)['host'] as String;
  final resolvedPort =
      (envConfig['database'] as Map<String, dynamic>)['port'] as String;
  final resolvedEndpoints = envConfig['endpoints'] as List;
  final unresolved = envConfig['missing'] as String;

  print('   - database.host: $resolvedHost (from environment)');
  print('   - database.port: $resolvedPort (from default)');
  print('   - endpoints:     $resolvedEndpoints');
  print('   - missing:       $unresolved (left unchanged)');
  print('');

  // ===========================================================================
  // Example 2: Key-name-driven node discovery (traverseAndCreate)
  // ===========================================================================

  print('2. Discovering keys by name with traverseAndCreate:');

  final directiveTree = <String, dynamic>{
    'plain': 'value',
    'link@shared@dev': '@',
    'nested': <String, dynamic>{'ref@profiles@prod': '...'},
  };

  final discovered = <String>[];
  traverseAndCreate(
    directiveTree,
    (name) => name.contains('@'),
    (key, value, location) => discovered.add('$key=$value'),
  );

  print('   Discovered keys: $discovered');
  print('');

  // ===========================================================================
  // Assertions
  // ===========================================================================

  // Example 1: environment substitution
  assert(resolvedHost == 'production.db.com');
  assert(resolvedPort == '5432'); // default applied
  assert(resolvedEndpoints[0] == 'https://api.example.com/api');
  assert(resolvedEndpoints[1] == 'https://api.example.com/health');
  assert(unresolved == r'${NOT_SET}'); // no value, no default

  // Example 2: key discovery
  assert(discovered.contains('link@shared@dev=@'));
  assert(discovered.contains('ref@profiles@prod=...'));
  assert(discovered.length == 2);
}

/// Standalone entry point.
void main() {
  prepareSampleProcess();
  run();
}
