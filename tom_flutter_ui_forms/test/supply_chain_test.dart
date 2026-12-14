import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// What this package exists for: an application takes the form system and the
/// widget base it stands on without `tom_flutter_ui`'s other widgets and
/// without the kernel's token handling.
///
/// Three things hold that, and each can break without a compile error:
///
/// - **The layering.** No library imports `package:tom_flutter_ui` or
///   `package:tom_core_kernel`: the forms stand on `tom_core_kernel_base`
///   alone, and the widget layer is built on them, never the reverse. A
///   foundation that reached the layer above it would close a cycle, which
///   presents as an unrelated helper being unexpectedly unreachable.
/// - **The sources.** No library imports an HTTP client or token handling, and
///   `dart:io` only behind the conditional export that picks the file opener
///   for the platform, so the package builds for the web.
/// - **The dependency closure.** `flutter pub deps --no-dev` lists none of the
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

  const forbiddenImports = [
    'package:tom_flutter_ui/',
    'package:tom_core_kernel/',
    'package:http/',
    'package:tom_crypto/',
  ];
  const forbiddenPackages = {
    'tom_crypto',
    'pointycastle',
    'asn1lib',
    'dart_jsonwebtoken',
    'tom_core_kernel',
    'tom_flutter_ui',
  };

  /// The one library that may import `dart:io`: the file opener's native half,
  /// which `file_opener.dart` exports only where `dart.library.io` exists.
  const ioHalf = 'lib/src/forms/files/file_opener_io.dart';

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

  test('SUPPLY-01: no library imports tom_flutter_ui, the kernel, an HTTP '
      'client or token handling', () {
    final offences = [
      for (final MapEntry(key: file, value: uris) in importsByFile().entries)
        for (final uri in uris)
          if (forbiddenImports.any(uri.startsWith)) '$file imports $uri',
    ];
    expect(offences, isEmpty);
  });

  test('SUPPLY-02: dart:io only in the file opener\'s native half', () {
    final importers = [
      for (final MapEntry(key: file, value: uris) in importsByFile().entries)
        if (uris.contains('dart:io')) file,
    ];
    expect(importers, [p.normalize(ioHalf)]);
    final opener = File(
      'lib/src/forms/files/file_opener.dart',
    ).readAsStringSync();
    expect(
      opener,
      contains("if (dart.library.io) 'file_opener_io.dart'"),
      reason: 'the native half is reached only through the conditional export',
    );
  });

  test('SUPPLY-03: the scan sees the imports: the forms import '
      'tom_core_kernel_base', () {
    // What stops SUPPLY-01 passing because it read nothing.
    final imports = importsByFile();
    expect(imports.length, greaterThan(100));
    expect(
      imports.values.expand((uris) => uris),
      contains('package:tom_core_kernel_base/tom_core_kernel_base.dart'),
    );
  });

  test('SUPPLY-04: the dependency closure (no dev dependencies) holds no '
      'crypto or JWT package, nor the kernel or tom_flutter_ui', () async {
    // `--json` cannot be combined with `--no-dev`, so the closure is walked
    // here: from the root's direct (non-dev) dependencies through each
    // package's own dependencies, which are never dev ones. `flutter test`
    // sets FLUTTER_ROOT; its `dart` resolves the Flutter SDK's packages.
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    final dart = flutterRoot == null ? 'dart' : '$flutterRoot/bin/dart';
    // A shell on Windows, where the Flutter SDK's `bin/dart` is `dart.bat`.
    final result = await Process.run(dart, [
      'pub',
      'deps',
      '--json',
    ], runInShell: Platform.isWindows);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final json = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    final byName = {
      for (final package in json['packages'] as List)
        (package as Map<String, dynamic>)['name'] as String: package,
    };
    final root = byName['tom_flutter_ui_forms']!;
    final names = <String>{};
    final pending = [...(root['directDependencies'] as List).cast<String>()];
    while (pending.isNotEmpty) {
      final name = pending.removeLast();
      if (!names.add(name)) continue;
      final package = byName[name];
      if (package == null) continue;
      pending.addAll((package['dependencies'] as List).cast<String>());
    }
    expect(
      names,
      contains('tom_core_kernel_base'),
      reason: 'the closure was read',
    );
    expect(names.intersection(forbiddenPackages), isEmpty);
  });
}
