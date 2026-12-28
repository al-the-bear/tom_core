// The D4rt rule `tom-core.barrel-exports` (declared in the agent container's
// buildkit_master.yaml, scope tom_ai/core): a barrel -- a file under a
// package's lib/ that declares nothing and exports at least one file
// unconditionally -- claims to inventory its directory. Every Dart file
// beside it must be reached by some barrel of the package through export
// chains, or be named by a `// not-exported: <file> — <reason>` marker in the
// barrel. A marker must name a file that is there, that no barrel reaches,
// and give its reason. Generated output (`*.reflection.dart`,
// `*.reflection_segment.dart`, `*.versioner.dart`, `*.g.dart`,
// `*.freezed.dart`) is skipped by shape; a forwarding library (one export of
// another package's `src/` file, nothing else) is no barrel. A directory
// without a barrel is not checked: placing a barrel there opts it in.
import 'package:tom_aibuild_base/scripting.dart';

const code = 'tom-core.barrel-exports';

const generated = [
  '.reflection.dart',
  '.reflection_segment.dart',
  '.versioner.dart',
  '.g.dart',
  '.freezed.dart',
];

final directive = RegExp(
  r'^[ \t]*(export|import|part|library)\b([^;]*);',
  multiLine: true,
);
final uriPattern = RegExp(r"'([^']+)'");
final marker = RegExp(
  r'^[ \t]*//[ \t]*not-exported:[ \t]*(\S+?\.dart)[ \t]*(?:[—-][ \t]*(.*))?$',
  multiLine: true,
);
final blockComment = RegExp(r'/\*[\s\S]*?\*/');
final lineComment = RegExp(r'^[ \t]*//.*$', multiLine: true);
final forward = RegExp(r"^export\s+'package:(\w+)/(src/[^']+)';\s*$");

bool isGenerated(String path) => generated.any((g) => path.endsWith(g));

String dirOf(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? '' : path.substring(0, i);
}

String baseName(String path) => path.substring(path.lastIndexOf('/') + 1);

/// [dir] joined with the relative [uri], `.` and `..` resolved.
String resolve(String dir, String uri) {
  final parts = <String>[];
  for (final s in '$dir/$uri'.split('/')) {
    if (s.isEmpty || s == '.') continue;
    if (s == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else {
      parts.add(s);
    }
  }
  return parts.join('/');
}

String uncommented(String text) =>
    text.replaceAll(blockComment, '').replaceAll(lineComment, '');

/// Declares nothing, owns no parts, and exports one URI unconditionally.
bool isBarrel(String text) {
  final body = uncommented(text);
  if (body.replaceAll(directive, '').trim().isNotEmpty) return false;
  var exports = false;
  for (final m in directive.allMatches(body)) {
    final keyword = m.group(1)!;
    final rest = m.group(2)!;
    if (keyword == 'part' && !rest.trim().startsWith('of')) return false;
    if (keyword == 'export' && uriPattern.allMatches(rest).length == 1) {
      exports = true;
    }
  }
  return exports;
}

/// The folder of package [name] in the scope (top level, or a sample under
/// tom_core_samples/), or null.
String? packageDir(CheckContext c, String name) {
  if (c.exists('$name/pubspec.yaml')) return name;
  if (c.exists('tom_core_samples/$name/pubspec.yaml')) {
    return 'tom_core_samples/$name';
  }
  return null;
}

/// Whether [text] only forwards to an existing `src/` file of another
/// package: such a library keeps a moved file's URI and is no barrel.
bool isForwarding(CheckContext c, String text) {
  final codeLines = [
    for (final l in text.split('\n'))
      if (l.trim().isNotEmpty && !l.trimLeft().startsWith('//')) l,
  ];
  if (codeLines.length != 1) return false;
  final m = forward.firstMatch(codeLines.first);
  if (m == null) return false;
  final dir = packageDir(c, m.group(1)!);
  return dir != null && c.exists('$dir/lib/${m.group(2)}');
}

/// The files of [sources] that [path] exports (both URIs of a conditional
/// export count).
List<String> exportedTargets(String path, String text, Set<String> sources) {
  final out = <String>[];
  for (final m in directive.allMatches(uncommented(text))) {
    if (m.group(1) == 'import') continue;
    for (final u in uriPattern.allMatches(m.group(2)!)) {
      final uri = u.group(1)!;
      if (uri.contains(':')) continue;
      final target = resolve(dirOf(path), uri);
      if (sources.contains(target)) out.add(target);
    }
  }
  return out;
}

/// Checks one package's barrels; answers how many it has.
int audit(CheckContext c, String package) {
  final sourceList = c.files('$package/lib/**.dart');
  final sources = sourceList.toSet();
  final barrels = <String, String>{};
  for (final path in sourceList) {
    if (isGenerated(path)) continue;
    final text = c.text(path) ?? '';
    if (isBarrel(text) && !isForwarding(c, text)) barrels[path] = text;
  }
  if (barrels.isEmpty) return 0;

  final reached = barrels.keys.toSet();
  final pending = [for (final e in barrels.entries) e.key];
  while (pending.isNotEmpty) {
    final path = pending.removeLast();
    final text = barrels[path] ?? c.text(path) ?? '';
    for (final target in exportedTargets(path, text, sources)) {
      if (reached.add(target)) pending.add(target);
    }
  }

  final names = barrels.keys.toList()..sort();
  for (final barrel in names) {
    final text = barrels[barrel]!;
    final dir = dirOf(barrel);
    final declared = <String, String>{};
    for (final m in marker.allMatches(text)) {
      declared[m.group(1)!] = (m.group(2) ?? '').trim();
    }
    for (final sibling in sourceList) {
      if (dirOf(sibling) != dir) continue;
      if (reached.contains(sibling) || isGenerated(sibling)) continue;
      final name = baseName(sibling);
      if (declared.containsKey(name)) continue;
      c.finding(
        '$code.unexported',
        '$barrel does not reach `$name`, beside it. Export it, or declare '
            'the omission with `// not-exported: $name — <reason>`',
        file: barrel,
        evidence: name,
      );
    }
    final markerNames = declared.keys.toList()..sort();
    for (final name in markerNames) {
      final target = resolve(dir, name);
      final line = c.lineOf(barrel, 'not-exported: $name');
      if (!c.exists(target)) {
        c.finding(
          '$code.stale-marker',
          '$barrel declares `$name` not exported, but there is no such file '
              'beside it; drop the marker',
          file: barrel,
          line: line,
          evidence: name,
        );
      } else if (reached.contains(target)) {
        c.finding(
          '$code.stale-marker',
          '$barrel declares `$name` not exported, but the barrels reach it; '
              'drop the marker',
          file: barrel,
          line: line,
          evidence: name,
        );
      }
      if (declared[name]!.isEmpty) {
        c.finding(
          '$code.no-reason',
          '$barrel declares `$name` not exported without saying why. Write '
              'the reason after an em dash',
          file: barrel,
          line: line,
          evidence: name,
        );
      }
    }
  }
  return barrels.length;
}

void check(CheckContext c) {
  final packages = <String>{
    for (final f in [
      ...c.files('*/pubspec.yaml'),
      ...c.files('*/*/pubspec.yaml'),
    ])
      dirOf(f),
  }.where((p) => c.files('$p/lib/**').isNotEmpty).toList()..sort();
  if (packages.isEmpty) {
    c.finding(
      '$code.no-packages',
      'no package with a lib/ found: wrong scope? (expected tom_ai/core)',
    );
    return;
  }
  var barrels = 0;
  for (final package in packages) {
    barrels += audit(c, package);
  }
  if (barrels == 0) {
    c.finding(
      '$code.no-barrels',
      'no barrels found in ${packages.length} package(s): the barrel '
          'detection has stopped matching',
    );
  }
}
