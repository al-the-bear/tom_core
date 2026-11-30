/// Demonstrates texts with parameters and texts read under a scope by code
/// that is no widget.
///
/// This example covers:
/// - `fillTextParams` — `${name}` placeholders filled from a map, in one pass
/// - `TomTexts` — a service captures the scope it was constructed in and
///   reads its texts as `<scope path>.<id>`
/// - the same service mounted under two scopes reads two sets of texts
///
/// To run this file on its own:
/// ```bash
/// dart run --enable-asserts example/samples/resources/06_scoped_texts_example.dart
/// ```
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../../sample_preamble.dart';

/// A component that is no widget: it holds the texts of the scope it was
/// constructed in.
class RenameService {
  final TomTexts _texts = TomTexts();

  /// The message shown after a rename.
  String done(String from, String to) =>
      _texts.text('rename.doneMessage', params: {'from': from, 'to': to});
}

void run() {
  print('=== 06: Scoped Texts Example ===\n');

  // ===========================================================================
  // Example 1: fillTextParams
  // ===========================================================================

  print('1. fillTextParams:');
  final filled = fillTextParams(r'Row has ${count} errors in ${field}.', {
    'count': 3,
    'field': 'Name',
  });
  final partly = fillTextParams(r'Hello ${name}, ${missing}', {'name': 'Ada'});
  print('   $filled');
  print('   $partly');
  print('');

  // ===========================================================================
  // Example 2: one service, mounted under two scopes
  // ===========================================================================

  print('2. TomTexts under two scopes:');
  TomTextResourceProvider.setAppResourceProvider(
    TomTextResourceProvider.from({
      'files': {
        'rename': {'doneMessage': r'Renamed ${from} to ${to}.'},
      },
      'explorer': {
        'rename': {'doneMessage': r'"${from}" is now "${to}".'},
      },
    }),
  );
  final inFiles = TomScope.withScope('files', () => RenameService());
  final inExplorer = TomScope.withScope('explorer', () => RenameService());
  final fromFiles = inFiles.done('a.txt', 'b.txt');
  final fromExplorer = inExplorer.done('a.txt', 'b.txt');
  print('   files:    $fromFiles');
  print('   explorer: $fromExplorer');
  print('');

  // ===========================================================================
  // Assertions
  // ===========================================================================

  assert(filled == 'Row has 3 errors in Name.');
  assert(partly == r'Hello Ada, ${missing}');
  assert(fromFiles == 'Renamed a.txt to b.txt.');
  assert(fromExplorer == '"a.txt" is now "b.txt".');
}

/// Standalone entry point.
void main() {
  prepareSampleProcess();
  run();
}
