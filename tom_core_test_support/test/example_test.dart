import 'dart:io';

import 'package:test/test.dart';

/// The example runs and reports success: it checks its own results.
void main() {
  test('EX-01: example/test_support_example.dart runs clean', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'example/test_support_example.dart',
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(
      '${result.stdout}',
      contains('test support example completed successfully.'),
    );
  });
}
