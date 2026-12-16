import 'dart:io';

import 'package:test/test.dart';

/// The package is a development dependency only: no package of tom_core or
/// tom_core_extensions takes it as a dependency, and no `lib/` file imports
/// it. A production import would pull the test database's drivers and
/// `package:test` into an application.
void main() {
  final roots = [Directory('..'), Directory('../../core_extension')];
  final packages = [
    for (final root in roots)
      if (root.existsSync())
        for (final dir in root.listSync().whereType<Directory>())
          if (File('${dir.path}/pubspec.yaml').existsSync()) dir,
  ];

  test('NP-01: no package depends on it outside dev_dependencies', () {
    final offenders = <String>[];
    for (final dir in packages) {
      final pubspec = File('${dir.path}/pubspec.yaml').readAsStringSync();
      final dependencies = RegExp(
        r'^dependencies:\n((?:[ \t#].*\n|\n)*)',
        multiLine: true,
      ).firstMatch(pubspec)?.group(1);
      if (dependencies != null &&
          RegExp(
            r'^\s+tom_core_test_support:',
            multiLine: true,
          ).hasMatch(dependencies)) {
        offenders.add(dir.path);
      }
    }
    expect(packages.length, greaterThan(10), reason: 'the scan read nothing');
    expect(offenders, isEmpty);
  });

  test('NP-02: no lib/ file imports it, but its own', () {
    final offenders = <String>[];
    for (final dir in packages) {
      if (dir.path.endsWith('tom_core_test_support')) continue;
      final lib = Directory('${dir.path}/lib');
      if (!lib.existsSync()) continue;
      for (final file in lib.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        if (file.readAsStringSync().contains(
          'package:tom_core_test_support/',
        )) {
          offenders.add(file.path);
        }
      }
    }
    expect(offenders, isEmpty);
  });
}
