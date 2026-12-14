import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// [path] with `/` between segments on every platform, as the documents and
/// the expectations name files; `dart:io` writes `\` on Windows.
extension on FileSystemEntity {
  String get posixPath => path.replaceAll(r'\', '/');
}

/// The tests and examples of this package reach it the way a consumer does:
/// through `package:tom_flutter_ui_forms/tom_flutter_ui_forms.dart`.
///
/// A file that imports a library by its `src/` path stays green when the
/// symbol it uses is dropped from the module barrel or the package barrel;
/// the break would surface in a consumer instead. So the rule is checked
/// directly, with an exemption only where the barrel cannot express what a
/// file needs, and each exemption says why.
///
/// The barrel's completeness — every module under `lib/src` exported — is held
/// here too, because a module never wired in is exactly what an import by path
/// would not notice.
void main() {
  group('package barrel completeness', () {
    test('every module under lib/src is exported from the package barrel', () {
      final barrel = File('lib/tom_flutter_ui_forms.dart').readAsStringSync();
      final exported = RegExp(r"^export\s+'src/([^/']+)", multiLine: true)
          .allMatches(barrel)
          .map((m) => m.group(1)!.replaceAll('.dart', ''))
          .toSet();
      final modules = Directory('lib/src')
          .listSync()
          .whereType<Directory>()
          .map((d) => d.uri.pathSegments.where((s) => s.isNotEmpty).last)
          .toSet();
      expect(modules, isNotEmpty, reason: 'lib/src should hold modules');
      expect(modules.difference(exported), isEmpty);
    });
  });

  group('the suite reaches the package the way consumers do', () {
    /// Files allowed to reach `package:tom_flutter_ui_forms/src/`, and why.
    const exempt = <String, String>{
      'test/forms/files/file_opener_test.dart':
          'asserts that the two halves of a conditional import agree with the '
          'half actually resolved, which needs all three by path; the '
          'file_opener trio is deliberately not exported, being internal '
          'plumbing behind TomFilePickers.toFileRef',
    };

    /// A directive naming `lib/src`, anchored to the start of a line so this
    /// file's own pattern does not match.
    final srcDirective = RegExp(
      '^(?:import|export) [\'"]package:tom_flutter_ui_forms/src/',
      multiLine: true,
    );

    Iterable<File> scannedSources() => ['test', 'example']
        .map(Directory.new)
        .expand((d) => d.listSync(recursive: true))
        .whereType<File>()
        .where((f) => f.posixPath.endsWith('.dart'))
        .where((f) => !f.posixPath.endsWith('.reflection.dart'));

    test('no test or example file reaches past the barrel', () {
      final sources = scannedSources().toList();
      expect(sources, isNotEmpty);
      final offenders =
          sources
              .map((f) => f.posixPath)
              .where((p) => !exempt.containsKey(p))
              .where((p) => srcDirective.hasMatch(File(p).readAsStringSync()))
              .toList()
            ..sort();
      expect(offenders, isEmpty);
    });

    test('every exemption is still real', () {
      for (final entry in exempt.entries) {
        final file = File(entry.key);
        expect(file.existsSync(), isTrue, reason: '${entry.key} is gone');
        expect(
          srcDirective.hasMatch(file.readAsStringSync()),
          isTrue,
          reason: '${entry.key} no longer reaches lib/src; drop the entry',
        );
      }
    });
  });
}
