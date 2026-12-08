import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// What this package exists for: a user interface takes the kernel's
/// observables, text resources, scopes, authorization model and
/// file-transfer contract without the kernel's token handling, its HTTP
/// client or the local file system.
///
/// Two things hold that, and both can break without a compile error:
///
/// - **The sources.** No library of the package imports `dart:io`,
///   `package:http` or `package:tom_crypto`. The package cannot import the
///   kernel, so what its libraries import directly is all they reach of
///   their own; one convenience import is enough to break it.
/// - **The dependency closure.** `dart pub deps --no-dev` lists none of the
///   crypto and JWT packages (`tom_crypto`, `pointycastle`, `asn1lib`,
///   `dart_jsonwebtoken`). A dependency added to the pubspec for one small
///   helper would bring them back for every consumer.
void main() {
  final lib = Directory('lib');
  final directive = RegExp(
    r'''^(?:import|export|part)\s+['"]([^'"]+)['"]''',
    multiLine: true,
  );
  // A conditional import names its alternatives after `if (...)`.
  final conditional = RegExp(r'''if\s*\([^)]*\)\s*['"]([^'"]+)['"]''');

  const forbiddenImports = ['dart:io', 'package:http/', 'package:tom_crypto/'];
  const forbiddenPackages = {
    'tom_crypto',
    'pointycastle',
    'asn1lib',
    'dart_jsonwebtoken',
  };

  /// Every URI each library of `lib/` names, by its path.
  Map<String, Set<String>> importsByFile() => {
    for (final file in lib.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.dart'))
        p.normalize(file.path): {
          for (final m in directive.allMatches(file.readAsStringSync()))
            m.group(1)!,
          for (final m in conditional.allMatches(file.readAsStringSync()))
            m.group(1)!,
        },
  };

  test('SUPPLY-01: no library imports dart:io, an HTTP client or token '
      'handling', () {
    final offences = [
      for (final MapEntry(key: file, value: uris) in importsByFile().entries)
        for (final uri in uris)
          if (forbiddenImports.any(uri.startsWith)) '$file imports $uri',
    ];
    expect(offences, isEmpty);
  });

  test('SUPPLY-02: the scan sees the imports: the text language imports '
      'package:intl', () {
    // What stops SUPPLY-01 passing because it read nothing.
    final imports = importsByFile();
    expect(imports.length, greaterThan(30));
    expect(
      imports.values.expand((uris) => uris),
      contains(startsWith('package:intl/')),
    );
  });

  test('SUPPLY-03: the dependency closure (no dev dependencies) holds no '
      'crypto or JWT package', () async {
    // `--json` cannot be combined with `--no-dev`, so the closure is walked
    // here: from the root's direct (non-dev) dependencies through each
    // package's own dependencies, which are never dev ones.
    final result = await Process.run(Platform.resolvedExecutable, [
      'pub',
      'deps',
      '--json',
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final json = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    final byName = {
      for (final package in json['packages'] as List)
        (package as Map<String, dynamic>)['name'] as String: package,
    };
    final root = byName['tom_core_kernel_base']!;
    final names = <String>{};
    final pending = [...(root['directDependencies'] as List).cast<String>()];
    while (pending.isNotEmpty) {
      final name = pending.removeLast();
      if (!names.add(name)) continue;
      pending.addAll((byName[name]!['dependencies'] as List).cast<String>());
    }
    expect(names, contains('tom_basics'), reason: 'the closure was read');
    expect(names.intersection(forbiddenPackages), isEmpty);
  });
}
