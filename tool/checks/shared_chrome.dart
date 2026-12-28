// The D4rt rule `tom-core.shared-chrome` (declared in the agent container's
// buildkit_master.yaml, scope tom_ai/core): a file copied between packages
// on purpose says so in its header comment ("Shared in shape with `a` /
// `b`."), and the copies agree about it.
//
// Two questions:
// - Is a copy declared? Two files of one basename in different packages'
//   lib/ whose code is identical once comments and whitespace are stripped
//   are copies, whether or not anybody said so.
// - Do the declarations agree? "Shared in shape with" is an equivalence:
//   every copy names exactly its connected component (declared pointers and
//   identical code together) minus itself.
// A pointer naming no package, or a package without the file, is a fault;
// so is a pointer outside the header comment (the first run of `///`
// lines), where a reader opening the file does not meet it.
import 'package:tom_aibuild_base/scripting.dart';

const code = 'tom-core.shared-chrome';

const skipDirs = {
  '.dart_tool',
  'build',
  '.git',
  'node_modules',
  '__pycache__',
  'ztmp',
  '.venv',
};

/// Generated code is written by a builder, so identical copies are a fact
/// about the builder rather than a duplication anybody maintains.
const generatedSuffixes = ['.reflection.dart', '.versioner.dart', '.g.dart'];

final pointer = RegExp(r'Shared in shape with\s+([^.]*)\.');
final packageName = RegExp(r'`([a-z][a-z0-9_]*)`');
final docLine = RegExp(r'^\s*///\s?([^\n]*)$');
final codeComment = RegExp(r'^\s*//');
final spaces = RegExp(r'\s+');

bool skipped(String path) {
  for (final part in path.split('/')) {
    if (skipDirs.contains(part)) return true;
  }
  return false;
}

String dirOf(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? '' : path.substring(0, i);
}

String baseName(String path) => path.substring(path.lastIndexOf('/') + 1);

/// Every package of the scope, by its directory name (what the pointers
/// spell), to its folder.
Map<String, String> packagesOf(CheckContext c) {
  final found = <String, String>{};
  for (final pubspec in c.files('**/pubspec.yaml')) {
    if (skipped(pubspec)) continue;
    final dir = dirOf(pubspec);
    found[baseName(dir)] = dir;
  }
  return found;
}

/// The header comment (the first unbroken run of `///` lines) flattened,
/// with the 1-based line it starts at (0 when there is none).
List<Object> header(List<String> lines) {
  var start = -1;
  final text = <String>[];
  for (var i = 0; i < lines.length; i++) {
    final m = docLine.firstMatch(lines[i]);
    if (m != null) {
      if (start < 0) start = i;
      text.add(m.group(1)!.trim());
    } else if (start >= 0) {
      break;
    }
  }
  return [text.join(' '), start + 1];
}

String flattenedDoc(List<String> lines) {
  final out = <String>[];
  for (final line in lines) {
    final m = docLine.firstMatch(line);
    if (m != null) out.add(m.group(1)!.trim());
  }
  return out.join(' ');
}

List<String> declaredIn(String text) {
  final m = pointer.firstMatch(text);
  if (m == null) return [];
  return [for (final n in packageName.allMatches(m.group(1)!)) n.group(1)!];
}

/// The lines without comments and blank lines, whitespace collapsed: what
/// a behavioural fix lands in.
String codeOf(List<String> lines) {
  final kept = <String>[];
  for (final line in lines) {
    if (codeComment.hasMatch(line) || line.trim().isEmpty) continue;
    kept.add(line.trim().split(spaces).join(' '));
  }
  return kept.join('\n');
}

/// One copy: `path`, `package`, `code`, `declared`, `headerLine`,
/// `misplaced`.
Map<String, Object> copyOf(CheckContext c, String path, String package) {
  final lines = c.lines(path);
  final head = header(lines);
  final declared = declaredIn(head[0] as String);
  final misplaced = declared.isEmpty && pointer.hasMatch(flattenedDoc(lines));
  return {
    'path': path,
    'package': package,
    'code': codeOf(lines),
    'declared': declared,
    'headerLine': head[1] as int,
    'misplaced': misplaced,
  };
}

String quoted(List<String> names) => names.map((n) => '`$n`').join(' / ');

List<Set<String>> components(Map<String, Set<String>> edges) {
  final seen = <String>{};
  final found = <Set<String>>[];
  for (final node in edges.keys) {
    if (seen.contains(node)) continue;
    final group = <String>{};
    final stack = [node];
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      if (group.contains(current)) continue;
      group.add(current);
      stack.addAll(edges[current] ?? const <String>{});
    }
    seen.addAll(group);
    found.add(group);
  }
  return found;
}

bool sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void checkGroup(
  CheckContext c,
  String name,
  List<Map<String, Object>> copies,
  Set<String> known,
) {
  final byPackage = <String, Map<String, Object>>{};
  for (final copy in copies) {
    byPackage[copy['package'] as String] = copy;
  }
  final edges = <String, Set<String>>{
    for (final p in byPackage.keys) p: <String>{},
  };
  for (final copy in copies) {
    final path = copy['path'] as String;
    final package = copy['package'] as String;
    for (final sibling in copy['declared'] as List<String>) {
      if (!byPackage.containsKey(sibling)) {
        final reason = known.contains(sibling)
            ? 'has no $name'
            : 'is not a package in this repository';
        c.finding(
          '$code.dangling',
          '$path: points at `$sibling`, which $reason',
          file: path,
          line: c.lineOf(path, '`$sibling`'),
          evidence: sibling,
        );
        continue;
      }
      edges[package]!.add(sibling);
      edges[sibling]!.add(package);
    }
  }

  // Identical code is a copy whether or not anybody said so.
  final identical = <String, List<String>>{};
  for (final copy in copies) {
    identical
        .putIfAbsent(copy['code'] as String, () => [])
        .add(copy['package'] as String);
  }
  for (final group in identical.values) {
    if (group.length < 2) continue;
    for (final a in group) {
      for (final b in group) {
        if (a != b) {
          edges[a]!.add(b);
          edges[b]!.add(a);
        }
      }
    }
  }

  // Every copy names its whole component, no more and no less.
  for (final group in components(edges)) {
    if (group.length < 2) continue;
    for (final package in group.toList()..sort()) {
      final copy = byPackage[package]!;
      final path = copy['path'] as String;
      final declared = List<String>.of(copy['declared'] as List<String>)
        ..sort();
      final expected = group.where((p) => p != package).toList()..sort();
      if (sameList(declared, expected)) continue;
      final says = declared.isEmpty
          ? 'carries no pointer'
          : 'points at ${quoted(declared)}';
      final headerLine = copy['headerLine'] as int;
      c.finding(
        '$code.incomplete',
        '$path: $says, but is shared with ${quoted(expected)}',
        file: path,
        line: headerLine > 0 ? headerLine : null,
        evidence: expected.join(','),
      );
    }
  }

  for (final copy in copies) {
    if (copy['misplaced'] as bool) {
      final path = copy['path'] as String;
      c.finding(
        '$code.misplaced',
        "$path: has a 'Shared in shape with' pointer outside its header "
            'comment, where a reader opening the file will not meet it '
            'before editing',
        file: path,
        line: c.lineOf(path, 'Shared in shape with'),
      );
    }
  }
}

void check(CheckContext c) {
  final packages = packagesOf(c);
  if (packages.isEmpty) {
    c.finding(
      '$code.empty',
      'no package (pubspec.yaml) under the scope: wrong scope? Refusing to '
          'report clean by reading nothing',
    );
    return;
  }
  final known = packages.keys.toSet();

  // Every hand-written lib/ file, by basename.
  final byName = <String, List<List<String>>>{};
  for (final package in packages.keys) {
    final dir = packages[package]!;
    for (final path in c.files('$dir/lib/**.dart')) {
      if (skipped(path)) continue;
      final name = baseName(path);
      if (generatedSuffixes.any((s) => name.endsWith(s))) continue;
      byName.putIfAbsent(name, () => []).add([path, package]);
    }
  }

  final names = byName.keys.toList()..sort();
  for (final name in names) {
    final entries = byName[name]!;
    if (entries.map((e) => e[1]).toSet().length < 2) continue;
    final copies = [for (final e in entries) copyOf(c, e[0], e[1])];
    checkGroup(c, name, copies, known);
  }
}
