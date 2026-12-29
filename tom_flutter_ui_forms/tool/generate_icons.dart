// ignore_for_file: avoid_print
// Generates tom_icons_generated.dart from Flutter SDK icon source files.
// Run with: buildkit :regenerate --only icons (the regenerate: entry of
// buildkit.yaml; `--check` says whether the committed table is current).
//
// Mirrored by tool/generate_colors.dart, and for the same reason: this script
// runs under plain `dart`, which has no `dart:ui`, so it cannot import Flutter
// and reflect over `Icons` / `CupertinoIcons`. It reads the SDK's own
// declarations instead.
//
// It emits no timestamp. The output has to reproduce byte-for-byte on a second
// run, because that is the only way to check the checked-in table against the
// installed SDK: you regenerate and look for a diff. A wall clock in the header
// makes every regeneration a diff even when no icon moved, which costs the
// table the one property that made it checkable.
import 'dart:convert';
import 'dart:io';

void main() async {
  final flutterSdk = _findFlutterSdk();
  if (flutterSdk == null) {
    print('Error: Could not find Flutter SDK');
    exit(1);
  }

  print('Flutter SDK: $flutterSdk');

  final materialSource = _packageSource('material_ui');
  final cupertinoSource = _packageSource('cupertino_ui');
  if (materialSource == null || cupertinoSource == null) {
    print(
      'Error: material_ui / cupertino_ui not resolved; run flutter pub get',
    );
    exit(1);
  }
  final materialIconsFile = File('${materialSource}icons.dart');
  final cupertinoIconsFile = File('${cupertinoSource}icons.dart');

  if (!materialIconsFile.existsSync()) {
    print('Error: Material icons file not found');
    exit(1);
  }
  if (!cupertinoIconsFile.existsSync()) {
    print('Error: Cupertino icons file not found');
    exit(1);
  }

  // Extract icon names
  final materialIcons = _extractIconNames(materialIconsFile.readAsStringSync());
  final cupertinoIcons = _extractIconNames(
    cupertinoIconsFile.readAsStringSync(),
  );

  print('Found ${materialIcons.length} Material icons');
  print('Found ${cupertinoIcons.length} Cupertino icons');

  // Generate the output file
  final output = _generateOutput(materialIcons, cupertinoIcons);

  // Write to lib/src/resource_auth/tom_icons_generated.dart
  final outputFile = File('lib/src/resource_auth/tom_icons_generated.dart');
  outputFile.writeAsStringSync(output);
  _format(flutterSdk, outputFile);

  print('Generated ${outputFile.path}');
  print('Total icons: ${materialIcons.length + cupertinoIcons.length}');
}

/// Formats the emitted file, because the checked-in table is formatted and the
/// point of the generator is that re-running it produces no diff.
///
/// The emitter writes one entry per line and lets the formatter decide where to
/// wrap; the longest icon names exceed 80 columns, so without this the raw
/// output differs from the committed file on about a hundred lines. Doing it
/// here rather than asking the caller to remember `dart format` keeps the
/// reproducibility a property of the generator rather than of the procedure.
void _format(String flutterSdk, File file) {
  // `dart.bat` on Windows, which only a shell starts.
  final result = Platform.isWindows
      ? Process.runSync('$flutterSdk\\bin\\dart.bat', [
          'format',
          file.path,
        ], runInShell: true)
      : Process.runSync('$flutterSdk/bin/dart', ['format', file.path]);
  if (result.exitCode != 0) {
    print('Error: dart format failed on ${file.path}');
    print(result.stderr);
    exit(1);
  }
}

String? _findFlutterSdk() {
  // The `flutter` on PATH, at <sdk>/bin/flutter: `which` finds it, or `where`
  // on Windows, which has no `which` and lists every match, one per line.
  try {
    final result = Process.runSync(Platform.isWindows ? 'where' : 'which', [
      'flutter',
    ]);
    if (result.exitCode == 0) {
      final flutterBin = (result.stdout as String).trim().split(
        RegExp(r'\r?\n'),
      )[0];
      final sdkDir = File(flutterBin).parent.parent;
      if (sdkDir.existsSync()) {
        return sdkDir.path;
      }
    }
  } on ProcessException {
    // No lookup command on this machine; FLUTTER_ROOT below may still say.
  }

  // Try FLUTTER_ROOT environment variable
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null && Directory(flutterRoot).existsSync()) {
    return flutterRoot;
  }

  return null;
}

List<String> _extractIconNames(String source) {
  final regex = RegExp(r'static const IconData (\w+)\s*=');
  final matches = regex.allMatches(source);
  return matches.map((m) => m.group(1)!).toList();
}

String _capitalize(String s) {
  if (s.isEmpty) return s;
  // Handle snake_case: ten_k -> TenK
  final parts = s.split('_');
  return parts
      .map((p) => p.isEmpty ? '' : p[0].toUpperCase() + p.substring(1))
      .join();
}

String _generateOutput(
  List<String> materialIcons,
  List<String> cupertinoIcons,
) {
  final buffer = StringBuffer();

  buffer.writeln('// GENERATED FILE - DO NOT EDIT');
  buffer.writeln('// Generated by: dart run tool/generate_icons.dart');
  buffer.writeln('//');
  buffer.writeln('// Extracted from the declarations of');
  buffer.writeln(
    '// material_ui and cupertino_ui, lib/src/icons.dart, in the order',
  );
  buffer.writeln('// they declare them.');
  buffer.writeln('//');
  buffer.writeln(
    '// No timestamp is emitted on purpose: this file has to reproduce',
  );
  buffer.writeln(
    '// byte-for-byte from a clean checkout, so the header records only what the',
  );
  buffer.writeln(
    '// contents actually depend on. A regeneration that changes nothing produces',
  );
  buffer.writeln(
    '// no diff, and a count that moved means the SDK icon set moved.',
  );
  buffer.writeln('//');
  buffer.writeln('// Material icons: ${materialIcons.length}');
  buffer.writeln('// Cupertino icons: ${cupertinoIcons.length}');
  buffer.writeln('// Total: ${materialIcons.length + cupertinoIcons.length}');
  buffer.writeln();
  buffer.writeln("import 'package:cupertino_ui/cupertino_ui.dart';");
  buffer.writeln("import 'package:material_ui/material_ui.dart';");
  buffer.writeln();
  buffer.writeln('/// Generated icon mappings for all Flutter icons.');
  buffer.writeln('///');
  buffer.writeln(
    '/// Material icons are prefixed with `m` (e.g., `mAdd`, `mSave`).',
  );
  buffer.writeln(
    '/// Cupertino icons are prefixed with `c` (e.g., `cShare`, `cBook`).',
  );
  buffer.writeln('///');
  buffer.writeln(
    '/// The original snake_case names are converted to PascalCase after the prefix.',
  );
  buffer.writeln(
    '/// Example: `arrow_back` -> `mArrowBack`, `left_chevron` -> `cLeftChevron`',
  );
  buffer.writeln('class GeneratedIcons {');
  buffer.writeln('  GeneratedIcons._();');
  buffer.writeln();
  buffer.writeln('  /// All Material icons, keyed by `m<PascalCaseName>`.');
  buffer.writeln('  static const Map<String, IconData> materialIcons = {');

  for (final icon in materialIcons) {
    final key = 'm${_capitalize(icon)}';
    buffer.writeln("    '$key': Icons.$icon,");
  }

  buffer.writeln('  };');
  buffer.writeln();
  buffer.writeln('  /// All Cupertino icons, keyed by `c<PascalCaseName>`.');
  buffer.writeln('  static const Map<String, IconData> cupertinoIcons = {');

  for (final icon in cupertinoIcons) {
    final key = 'c${_capitalize(icon)}';
    buffer.writeln("    '$key': CupertinoIcons.$icon,");
  }

  buffer.writeln('  };');
  buffer.writeln();
  buffer.writeln('  /// Resolves an icon by name.');
  buffer.writeln('  ///');
  buffer.writeln('  /// Names starting with `m` look up Material icons.');
  buffer.writeln('  /// Names starting with `c` look up Cupertino icons.');
  buffer.writeln('  static IconData? resolve(String name) {');
  buffer.writeln('    return materialIcons[name] ?? cupertinoIcons[name];');
  buffer.writeln('  }');
  buffer.writeln();
  buffer.writeln('  /// Whether an icon with [name] exists.');
  buffer.writeln('  static bool exists(String name) {');
  buffer.writeln(
    '    return materialIcons.containsKey(name) || cupertinoIcons.containsKey(name);',
  );
  buffer.writeln('  }');
  buffer.writeln('}');

  return buffer.toString();
}

/// The `lib/src/` folder of [package] as this package resolves it.
///
/// The tables mirror the `Colors` / `Icons` the package's code uses, which on
/// Flutter 3.50 are `material_ui`'s and `cupertino_ui`'s, not the SDK's
/// deprecated copies. The package is found from this script's own path, not
/// the working directory, because the generator may run from any directory
/// (the `generated.fresh` rule's run among them); its
/// `.dart_tool/package_config.json` names where each package is (run
/// `flutter pub get` in the package first).
String? _packageSource(String package) {
  final root = File.fromUri(Platform.script).parent.parent;
  final config = File('${root.path}/.dart_tool/package_config.json');
  if (!config.existsSync()) return null;
  final packages =
      (jsonDecode(config.readAsStringSync()) as Map)['packages'] as List;
  for (final entry in packages.cast<Map>()) {
    if (entry['name'] != package) continue;
    final rootUri = config.uri.resolve('${entry['rootUri']}/');
    return Directory.fromUri(rootUri.resolve('lib/src/')).path;
  }
  return null;
}
