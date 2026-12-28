// The D4rt rule `tom-core.overview-inventory` (declared in the agent
// container's buildkit_master.yaml, scope tom_ai/core): the quest overview
// `_ai/quests/tom_core/overview.tom_core.md` states each package's size twice,
// in its Package Inventory table and in a Structure line per package, and both
// are recomputed here from the package's files by the counting rules written
// beside the table:
//
// - modules: directories under the package's module root;
// - source files: `lib/**/*.dart` minus generated output;
// - test files: `*_test.dart` anywhere under `test/`;
// - examples: `example/**/*.dart` minus generated output;
// - doc pages: `doc/**/*.md` outside `doc/api/`; API summaries: the `*.md`
//   under `doc/api/`.
//
// A cell holding `—` or `flat` claims nothing. An overview that is missing, or
// a table or Structure lines that parse to fewer than five packages, is not
// measured (a finding), never clean.
//
// The overview lies outside the scope (`../../_ai/...` from tom_ai/core) and
// half of the packages in the sibling repository `tom_ai/core_extension`: the
// first is read through `c.text`, the second listed with dart:io, so the rule
// is declared `deterministic: false` (its cache key cannot cover them).
// Files are those on disk outside hidden and build folders, as the check
// runner's snapshot lists them, not `git ls-files`.
import 'dart:io';

import 'package:tom_aibuild_base/scripting.dart';

const code = 'tom-core.overview-inventory';
const overview = '../../_ai/quests/tom_core/overview.tom_core.md';
const extensions = '../core_extension';
const samples = 'tom_core_samples';

const generated = [
  '.reflection.dart',
  '.reflection_segment.dart',
  '.versioner.dart',
  '.g.dart',
  '.b.dart',
];

/// Each package's module root, relative to the package.
const moduleRoots = {
  'tom_core_kernel': 'lib/src/tombase',
  'tom_core_kernel_base': 'lib/src/tombase',
  'tom_core_server': 'lib/src/tomserver',
  'tom_core_flutter': 'lib/src/tomclient',
  'tom_flutter_ui': 'lib/src',
  'tom_flutter_ui_forms': 'lib/src',
  'tom_core_agentic': 'lib/src',
  'tom_core_secrets_providers': 'lib/src',
};

const columns = ['modules', 'source', 'tests', 'examples', 'docs', 'api'];

/// Folder names the listing never enters (besides hidden ones and those
/// holding `@`), as the check runner's snapshot.
const skipped = {
  'build',
  'testlog',
  'node_modules',
  'coverage',
  '__pycache__',
  'ztmp',
};

void check(CheckContext c) {
  final text = c.text(overview);
  if (text == null) {
    c.finding(
      '$code.not-measured',
      'the quest overview $overview is missing: nothing measured',
    );
    return;
  }
  final table = tableClaims(text);
  final structure = structureClaims(text);
  if (table.length < 5 || structure.length < 5) {
    c.finding(
      '$code.not-measured',
      'the overview\'s table or Structure lines parsed to '
          '${table.length} / ${structure.length} packages: nothing measured',
      file: overview,
    );
    return;
  }
  final cache = <String, Map<String, int>>{};
  Map<String, int> measured(String package) =>
      cache.putIfAbsent(package, () => measure(package, filesOf(c, package)));
  report(c, 'table', table, measured, text);
  report(c, 'structure', structure, measured, text);
}

void report(
  CheckContext c,
  String where,
  Map<String, Map<String, int>> claims,
  Map<String, int> Function(String) measured,
  String text,
) {
  final packages = claims.keys.toList()..sort();
  for (final package in packages) {
    final actual = measured(package);
    final said = claims[package]!;
    for (final column in columns) {
      if (!said.containsKey(column) || !actual.containsKey(column)) continue;
      if (actual[column] != said[column]) {
        c.finding(
          '$code.$where',
          '$package: $column says ${said[column]}, is ${actual[column]} '
              '(${where == 'table' ? 'Package Inventory table' : 'Structure line'})',
          file: overview,
          line: where == 'table'
              ? lineOf(text, '| $package |', after: '## Package Inventory')
              : lineOf(text, '### $package'),
          evidence: '$package.$column',
        );
      }
    }
  }
}

/// The 1-based line starting with [needle], the first after the line
/// [after] when given.
int? lineOf(String text, String needle, {String? after}) {
  final lines = text.split('\n');
  var seen = after == null;
  for (var i = 0; i < lines.length; i++) {
    if (!seen) {
      seen = lines[i].trimRight() == after;
    } else if (lines[i].startsWith(needle)) {
      return i + 1;
    }
  }
  return null;
}

/// The files of [package], relative to it: in this repository (at its top
/// level or under `tom_core_samples/`) from the snapshot, in
/// `tom_ai/core_extension` from the disk. A folder with a `pubspec.yaml`
/// wins over one that merely exists.
List<String> filesOf(CheckContext c, String package) {
  if (c.exists('$package/pubspec.yaml')) return scoped(c, package);
  final ext = Directory('${c.folder}/$extensions/$package');
  if (File('${ext.path}/pubspec.yaml').existsSync()) return listed(ext);
  if (c.exists('$samples/$package/pubspec.yaml')) {
    return scoped(c, '$samples/$package');
  }
  if (ext.existsSync()) return listed(ext);
  return scoped(c, package);
}

List<String> scoped(CheckContext c, String dir) => [
  for (final f in c.files('$dir/**')) f.substring(dir.length + 1),
];

List<String> listed(Directory root) {
  final out = <String>[];
  void walk(Directory dir, String rel) {
    for (final e in dir.listSync(followLinks: false)) {
      final name = e.path.substring(e.path.lastIndexOf('/') + 1);
      final path = rel.isEmpty ? name : '$rel/$name';
      if (e is Directory) {
        if (name.startsWith('.') || name.contains('@')) continue;
        if (skipped.contains(name)) continue;
        walk(e, path);
      } else if (e is File) {
        out.add(path);
      }
    }
  }

  walk(root, '');
  return out;
}

bool isDart(String f) {
  if (!f.endsWith('.dart')) return false;
  for (final g in generated) {
    if (f.endsWith(g)) return false;
  }
  return true;
}

/// The six counts for [package] from its [files].
Map<String, int> measure(String package, List<String> files) {
  var source = 0, tests = 0, examples = 0, docs = 0, api = 0;
  for (final f in files) {
    if (f.startsWith('lib/') && isDart(f)) source++;
    if (f.startsWith('test/') && f.endsWith('_test.dart')) tests++;
    if (f.startsWith('example/') && isDart(f)) examples++;
    if (f.startsWith('doc/') && f.endsWith('.md')) {
      if (f.startsWith('doc/api/')) {
        api++;
      } else {
        docs++;
      }
    }
  }
  final counts = <String, int>{
    'source': source,
    'tests': tests,
    'examples': examples,
    'docs': docs,
    'api': api,
  };
  final root = moduleRoots[package];
  if (root != null) {
    final prefix = '$root/';
    final modules = <String>{};
    for (final f in files) {
      if (!f.startsWith(prefix)) continue;
      final rest = f.substring(prefix.length);
      final slash = rest.indexOf('/');
      if (slash > 0) modules.add(rest.substring(0, slash));
    }
    counts['modules'] = modules.length;
  }
  return counts;
}

/// `{package: {column: number}}` from the Package Inventory table.
Map<String, Map<String, int>> tableClaims(String text) {
  final at = text.indexOf('## Package Inventory');
  var section = at < 0
      ? text
      : text.substring(at + '## Package Inventory'.length);
  final end = section.indexOf('\n## ');
  if (end >= 0) section = section.substring(0, end);
  final claims = <String, Map<String, int>>{};
  final row = RegExp(r'^\| (tom_\w+) \|(.+)\|\s*$', multiLine: true);
  final digits = RegExp(r'^\d+$');
  for (final m in row.allMatches(section)) {
    final values = m.group(2)!.split('|').map((v) => v.trim()).toList();
    final cells = <String, int>{};
    for (var i = 0; i < columns.length && i < values.length; i++) {
      if (digits.hasMatch(values[i])) cells[columns[i]] = int.parse(values[i]);
    }
    claims[m.group(1)!] = cells;
  }
  return claims;
}

/// The Structure line's file counts.
final structurePatterns = {
  'modules': RegExp(r'(\d+) modules under'),
  'source': RegExp(r'(\d+) source files'),
  'tests': RegExp(r'(\d+) test\s+files'),
  'examples': RegExp(r'(\d+)\s+example\s+files'),
  'docs': RegExp(r'(\d+)\s+documentation\s+pages'),
  'api': RegExp(r'(\d+)\s+API\s+summar(?:y|ies)'),
};

/// `{package: {column: number}}` from each `### <package>` Structure line.
Map<String, Map<String, int>> structureClaims(String text) {
  final claims = <String, Map<String, int>>{};
  final block = RegExp(
    r'^### (tom_\w+)[^\n]*\n\n\*\*Structure:\*\*(.+?)\n\n',
    multiLine: true,
    dotAll: true,
  );
  for (final m in block.allMatches(text)) {
    final body = m.group(2)!.split(RegExp(r'\s+')).join(' ');
    final cells = <String, int>{};
    for (final column in columns) {
      final hit = structurePatterns[column]!.firstMatch(body);
      if (hit != null) cells[column] = int.parse(hit.group(1)!);
    }
    claims[m.group(1)!] = cells;
  }
  return claims;
}
