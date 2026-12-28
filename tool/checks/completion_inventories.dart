// The D4rt rule `tom-core.completion-inventories` (declared in the agent
// container's buildkit_master.yaml, scope tom_ai/core): the completion
// documents of the tom_core quest (`_ai/quests/tom_core/completion/`, the
// parameter `completion`, relative to the scope) state measurements of
// tom_core and tom_core_extensions (`tom_ai/core_extension`) by hand, and
// every one is taken again here from the tree:
//
// - `lines`: a file's length in an inventory table's `Lines` column or beside
//   its row in a layout block (`main.dart  boot (107 lines)`);
// - `layout`: a layout-block row naming a file the package does not have;
// - `unknown` / `absent`: a tabulated file not in the module directory, a
//   file of the directory the table does not list;
// - `header`: the module header's file count, line total or `readme.md (K
//   lines)` aside;
// - `count`: a sub-folder map row's `Types` (the public `Tom` classes declared
//   under it), or a sub-folder missing from the map;
// - `barrel`: a `barrel — N exports` label against the file's `export`
//   directives, or a barrel label without a count;
// - `pkginv`: an atom of a package document's opening census (files, Dart
//   files, `N under `lib/`` and the like, hand-written files and lines, SQL
//   migrations, assets), or an atom the package has and the census omits;
// - `libsize`: a server package document's `lib/` size paragraph;
// - `index`: an overview entry's restated file count or line total, or its
//   link to a document that is not there;
// - `overview`: a `### Changed submodules (15)` tally against the `####`
//   entries beneath it;
// - `screens`: a demo-screen count against the demo application's own list;
// - `prose`: a length or a file count written into a sentence no audit above
//   reads.
//
// `not-measured`: the folder is missing, or no document measures anything (a
// checker that stops reading reports a clean tree).
//
// Run as a DCli script (`buildkit :dcli tool/checks/completion_inventories.dart`
// in tom_ai/core) its `main` is the repair: it writes back every measurement
// the rule can re-take (lines, header, count, barrel, pkginv, libsize, index,
// overview) into the completion documents, and nothing else. It never
// re-wraps a line; the faults it leaves need a hand.
//
// A package's files are those on disk that its repository does not ignore
// (its `.gitignore` files read here), not `git ls-files`: a rule cannot run
// git. Reading `_ai` and the sibling repository is why the rule is declared
// `deterministic: false`.
import 'dart:convert';
import 'dart:io';

import 'package:tom_aibuild_base/scripting.dart';

const code = 'tom-core.completion-inventories';
const defaultCompletion = '../../_ai/quests/tom_core/completion';
const samples = 'tom_core_samples';

// ---------------------------------------------------------------------------
// Patterns

const number = r'\d(?:[\d   ]*\d)?';
const branch = ' │├└─';

final modulePath = RegExp(r'`(tom_\w+/lib/src/[\w/]+?)/?`');
final packagePath = RegExp(r'^`(tom_\w+(?:/[\w/]+?)?)/?`\s+—', multiLine: true);
final layoutFence = RegExp(
  r'^```text\n(.*?)^```',
  multiLine: true,
  dotAll: true,
);
final barrelLabel = RegExp(r'\bbarrel\s+—\s+(\d+)\s+exports');
final bareBarrel = RegExp(r'\b(barrel)\b');
final exportDirective = RegExp(r'^export\s', multiLine: true);
final layoutLines = RegExp(r'(~\s*)?(' + number + r')\s*(k\s+)?lines\b');
final pkgFiles = RegExp(r'—\s*(' + number + r')\s+files\b');
final pkgDart = RegExp(r'of\s+which\s+(' + number + r')\s+are\s+Dart\b');
final pkgUnder = RegExp(
  r'(' + number + r')\s+under\s+`(lib|bin|test|example)/`',
);
final pkgSegment = RegExp(r'under\s+`(lib|bin|test|example)/`\s*\(([^)]*)\)');
final pkgLines = RegExp(r'(' + number + r')\s+(?:hand-written\s+)?lines');
final pkgHand = RegExp(r'(' + number + r')\s+hand-written(?!\s+lines)');
final pkgSql = RegExp(
  r'(' + number + r')\s+(?:are|is)\s+(?:an?\s+)?SQL\s+migrations?\b',
);
final pkgAssets = RegExp(
  r'(' + number + r')\s+(?:are|is)\s+(?:an?\s+)?assets?\b',
);
final tableHeader = RegExp(r'^\|\s*File\s*\|\s*Lines\s*\|');
final tableRow = RegExp(r'^\|\s*`([^`]+)`\s*\|\s*(\d+)\s*\|', multiLine: true);
final mapHeader = RegExp(r'^\|\s*Sub-folder\s*\|.*\|\s*Types\s*\|');
final mapRow = RegExp(
  r'^\|\s*`([\w/]+)/`\s*\|.*\|\s*(\d+)\s*\|\s*$',
  multiLine: true,
);

/// A public `Tom` class declaration; mirrors `declarationPattern` in
/// tom_flutter_ui/test/widgets/widget_census.dart.
final declaration = RegExp(
  r'^(?:abstract\s+|base\s+|final\s+|sealed\s+|interface\s+|mixin\s+)*'
  r'class\s+(Tom\w+)(?:<[^>]*>)?\s*[^{]*\{',
  multiLine: true,
);

/// Generated Dart output: counted as files and Dart files, never as
/// hand-written code.
const generatedDart = ['.reflection.dart', '.reflection_segment.dart'];

final numberWords = buildNumberWords();

Map<String, int> buildNumberWords() {
  final words = <String, int>{
    'one': 1,
    'two': 2,
    'three': 3,
    'four': 4,
    'five': 5,
    'six': 6,
    'seven': 7,
    'eight': 8,
    'nine': 9,
    'ten': 10,
    'eleven': 11,
    'twelve': 12,
    'thirteen': 13,
    'fourteen': 14,
    'fifteen': 15,
    'sixteen': 16,
    'seventeen': 17,
    'eighteen': 18,
    'nineteen': 19,
    'twenty': 20,
  };
  final units = words.keys.take(9).toList();
  final tens = {'twenty': 20, 'thirty': 30, 'forty': 40};
  for (final ten in tens.keys) {
    for (final unit in units) {
      words['$ten-$unit'] = tens[ten]! + words[unit]!;
    }
  }
  return words;
}

/// Longest first, so `six` cannot win against `sixteen`, nor `three` against
/// `twenty-three`.
final wordAlternation = buildWordAlternation();

String buildWordAlternation() {
  final words = numberWords.keys.toList();
  words.sort((a, b) => b.length.compareTo(a.length));
  return words.join('|');
}

final moduleFilesClaim = RegExp(
  r'—\s*(' +
      number +
      r'|' +
      wordAlternation +
      r')\s+(source\s+|Dart\s+)?files?\b',
  caseSensitive: false,
);
final breakdownReadme = RegExp(
  r'\s*\([^()]*readme[^()]*\)',
  caseSensitive: false,
);
final moduleLines = RegExp(r'(~\s*)?(' + number + r')\s+lines\b');
final readmeClaim = RegExp(r'`readme\.md`\s+\((\d+)\s+lines\)');
final libTotal = RegExp(
  r'^`lib/`\s+(?:totals|is)\s+(' + number + r')\s+lines\b',
  multiLine: true,
);
final libFiles = RegExp(
  r'across\s+(' + number + r'|' + wordAlternation + r')\s+files\b',
  caseSensitive: false,
);
final libFile = RegExp(r'`([\w.]+\.dart)`\s+(?:is\s+)?(' + number + r')\b');

final proseLength = RegExp(
  r'(?<![\p{L}\p{N}_.])(' + number + r')\s*[kK]?\s*[-‑]?\s*lines?\b',
  unicode: true,
);
final proseExempt = RegExp(
  number +
      r'\s*[-‑]?\s*lines?\s+'
          r'(?:further\s+)?(?:down|up|below|above|later|earlier|on|back)\b',
  caseSensitive: false,
);
final proseFiles = RegExp(
  r'(?<![\p{L}\p{N}_.\-‑])(' +
      number +
      r')\s+'
          r'(?:(?:source|Dart|test|library|hand-written|generated)\s+)?files?\b',
  unicode: true,
);

final indexSection = RegExp(
  r'^#### +`[^`]+`\s*\n+\[`([^`]+\.md)`\]\([^)]*\)\s*\n+(.+?)(?=\n\n|(?![\s\S]))',
  multiLine: true,
  dotAll: true,
);
final indexFiles = RegExp(
  r'\b(' +
      number +
      r'|' +
      wordAlternation +
      r')\s+(source\s+|Dart\s+)?(?:[a-z]+\s+)?files?\b',
  caseSensitive: false,
);
final besidesBarrel = RegExp(r'\s*(?:,[^.]*?)?\bbesides\s+the\s+barrel\b');
final indexLines = RegExp(
  r'(~\s*|\broughly\s+)?(' +
      number +
      r')[\s-]+lines?\b|'
          r'(~\s*|\broughly\s+)?(' +
      number +
      r')-line\b',
);
final indexPkgFiles = RegExp(r'\b(' + number + r')\s+files,\s+of\s+which\b');

final overviewModule = RegExp(r'^#### `([\w/]+)`\s*$', multiLine: true);
final overviewTally = RegExp(r'^### [^\n(]*\((\d+)\)\s*$', multiLine: true);
final overviewBoundary = RegExp(r'^#{2,3} (?!#)', multiLine: true);

final screenCount = RegExp(
  r'(' +
      number +
      r')[\s-]+(?:demo screens|demos\b|tile list|full-featured demos)',
);

/// Where each demo application declares its screens: the file, and the
/// pattern of one screen in it.
final screenSources = <String, List<Object>>{
  'tom_flutter_ui_test': [
    'test/demo_harness.dart',
    RegExp(r'^  \(', multiLine: true),
  ],
  'tom_flutter_form_test': [
    'lib/main.dart',
    RegExp(r'^        _DemoTile\(', multiLine: true),
  ],
};

// ---------------------------------------------------------------------------
// The trees: tom_core and tom_core_extensions

var coreRoot = '';
var roots = <String>[];
var textCache = <String, String>{};
var moduleFilesCache = <String, List<String>>{};
var trackedCache = <String, List<String>?>{};
var ignoreCache = <String, List<IgnoreRule>>{};

void setUp(String core) {
  coreRoot = normalize(core);
  final extensions = normalize('$coreRoot/../core_extension');
  roots = [coreRoot];
  if (isDir(extensions)) roots.add(extensions);
  textCache = {};
  moduleFilesCache = {};
  trackedCache = {};
  ignoreCache = {};
}

String normalize(String path) {
  final out = <String>[];
  for (final part in path.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..' && out.isNotEmpty && out.last != '..') {
      out.removeLast();
    } else {
      out.add(part);
    }
  }
  return (path.startsWith('/') ? '/' : '') + out.join('/');
}

String baseName(String path) => path.substring(path.lastIndexOf('/') + 1);

bool isFile(String path) =>
    FileSystemEntity.typeSync(path) == FileSystemEntityType.file;

bool isDir(String path) =>
    FileSystemEntity.typeSync(path) == FileSystemEntityType.directory;

bool exists(String path) =>
    FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;

/// The text of [path] as Python's `read_text` gives it: UTF-8 with bad bytes
/// replaced, line ends made `\n`.
String readText(String path) {
  final cached = textCache[path];
  if (cached != null) return cached;
  var text = '';
  try {
    text = utf8.decode(File(path).readAsBytesSync(), allowMalformed: true);
  } catch (_) {
    text = '';
  }
  if (text.contains('\r')) {
    text = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  }
  textCache[path] = text;
  return text;
}

/// The directory of the package (or root-level folder) [name]: in whichever
/// root holds it, or under the core's `tom_core_samples/`.
String packageDir(String name) {
  for (final root in roots) {
    if (isFile('$root/$name/pubspec.yaml')) return '$root/$name';
  }
  if (isFile('$coreRoot/$samples/$name/pubspec.yaml')) {
    return '$coreRoot/$samples/$name';
  }
  for (final root in roots) {
    if (exists('$root/$name')) return '$root/$name';
  }
  return '$coreRoot/$name';
}

/// The absolute path of a root-relative path; its first segment names the
/// package.
String at(String relative) {
  final parts = [
    for (final p in relative.split('/'))
      if (p.isNotEmpty && p != '.') p,
  ];
  if (parts.isEmpty) return coreRoot;
  final dir = packageDir(parts.first);
  return parts.length == 1 ? dir : '$dir/${parts.skip(1).join('/')}';
}

final forward = RegExp(r"^export\s+'package:(\w+)/(src/[^']+)';\s*$");

/// The file a forwarding library forwards to, else null.
String? forwardedTo(String path) {
  final code = <String>[];
  for (final line in readText(path).split('\n')) {
    if (line.trim().isEmpty || line.trimLeft().startsWith('//')) continue;
    code.add(line);
  }
  if (code.length != 1) return null;
  final m = forward.firstMatch(code.first);
  if (m == null) return null;
  final target = '${packageDir(m.group(1)!)}/lib/${m.group(2)!}';
  return isFile(target) ? target : null;
}

String readSource(String path) => readText(forwardedTo(path) ?? path);

/// Lines as `wc -l` counts them, through a forwarding library.
int lineCount(String path) => countOf(readSource(path), '\n');

int countOf(String text, String needle, [int start = 0, int? end]) {
  final stop = end ?? text.length;
  var n = 0;
  var i = text.indexOf(needle, start);
  while (i >= 0 && i < stop) {
    n++;
    i = text.indexOf(needle, i + needle.length);
  }
  return n;
}

/// The entries directly in [dir], sorted by name: `[path, isDir, isFile]`
/// with links followed for the type.
List<String> children(String dir) {
  final out = <String>[];
  try {
    for (final e in Directory(dir).listSync(followLinks: false)) {
      out.add(e.path);
    }
  } catch (_) {}
  out.sort();
  return out;
}

/// Every file below [dir] (Python's `rglob('*')` + `is_file`): symlinked
/// folders are not entered.
List<String> filesBelow(String dir) {
  final out = <String>[];
  void walk(String d) {
    for (final path in children(d)) {
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.directory) {
        walk(path);
      } else if (isFile(path)) {
        out.add(path);
      }
    }
  }

  walk(dir);
  out.sort();
  return out;
}

/// The files a module header counts: recursed only when the module has
/// sub-folders.
List<String> moduleFiles(String module) {
  final cached = moduleFilesCache[module];
  if (cached != null) return cached;
  final direct = children(module);
  final files = direct.any(isDir)
      ? filesBelow(module)
      : [
          for (final p in direct)
            if (isFile(p)) p,
        ];
  moduleFilesCache[module] = files;
  return files;
}

Set<String> declaredTypes(String folder) {
  final names = <String>{};
  for (final source in filesBelow(folder)) {
    if (!source.endsWith('.dart')) continue;
    for (final m in declaration.allMatches(readSource(source))) {
      names.add(m.group(1)!);
    }
  }
  return names;
}

// ---------------------------------------------------------------------------
// A package's files: on disk, less what its repository ignores

class IgnoreRule {
  IgnoreRule(this.base, this.pattern, this.negated, this.dirOnly);

  /// The folder of the `.gitignore`, absolute.
  final String base;
  final RegExp pattern;
  final bool negated;
  final bool dirOnly;
}

List<IgnoreRule> ignoreRulesOf(String dir) {
  final cached = ignoreCache[dir];
  if (cached != null) return cached;
  final rules = <IgnoreRule>[];
  final file = '$dir/.gitignore';
  if (isFile(file)) {
    for (var line in readText(file).split('\n')) {
      line = line.trimRight();
      if (line.isEmpty || line.startsWith('#')) continue;
      var negated = false;
      if (line.startsWith('!')) {
        negated = true;
        line = line.substring(1);
      }
      var dirOnly = false;
      if (line.endsWith('/')) {
        dirOnly = true;
        line = line.substring(0, line.length - 1);
      }
      if (line.isEmpty) continue;
      final anchored = line.contains('/');
      if (line.startsWith('/')) line = line.substring(1);
      final body = globToRegex(line);
      rules.add(
        IgnoreRule(
          dir,
          RegExp(anchored ? '^$body\$' : '(?:^|/)$body\$'),
          negated,
          dirOnly,
        ),
      );
    }
  }
  ignoreCache[dir] = rules;
  return rules;
}

String globToRegex(String glob) {
  final b = StringBuffer();
  var i = 0;
  while (i < glob.length) {
    final ch = glob[i];
    if (ch == '*') {
      if (i + 1 < glob.length && glob[i + 1] == '*') {
        final atStart = i == 0 || glob[i - 1] == '/';
        final next = i + 2 < glob.length ? glob[i + 2] : '';
        if (atStart && next == '/') {
          b.write('(?:.*/)?');
          i += 3;
          continue;
        }
        if (atStart && next.isEmpty) {
          b.write('.*');
          i += 2;
          continue;
        }
        b.write('[^/]*');
        i += 2;
        continue;
      }
      b.write('[^/]*');
    } else if (ch == '?') {
      b.write('[^/]');
    } else if (ch == '[') {
      final close = glob.indexOf(']', i + 1);
      if (close > i + 1) {
        var cls = glob.substring(i + 1, close);
        if (cls.startsWith('!')) cls = '^${cls.substring(1)}';
        b.write('[$cls]');
        i = close + 1;
        continue;
      }
      b.write(r'\[');
    } else if (ch == r'\' && i + 1 < glob.length) {
      b.write(RegExp.escape(glob[i + 1]));
      i += 2;
      continue;
    } else {
      b.write(RegExp.escape(ch));
    }
    i++;
  }
  return b.toString();
}

/// Whether [path] (absolute) is ignored by [rules], the outermost
/// `.gitignore`'s first: the last rule that matches decides.
bool ignored(List<IgnoreRule> rules, String path, bool directory) {
  var result = false;
  for (final rule in rules) {
    if (rule.dirOnly && !directory) continue;
    if (!path.startsWith('${rule.base}/')) continue;
    final rel = path.substring(rule.base.length + 1);
    if (rule.pattern.hasMatch(rel)) result = !rule.negated;
  }
  return result;
}

/// The files of [package] relative to it: what `git ls-files` lists there,
/// taken from the disk (the files its repository's `.gitignore` files do not
/// ignore). Null when the package lies in no root.
List<String>? trackedFiles(String package) {
  if (trackedCache.containsKey(package)) return trackedCache[package];
  String? root;
  for (final r in roots) {
    if (package == r || package.startsWith('$r/')) root = r;
  }
  if (root == null) {
    trackedCache[package] = null;
    return null;
  }
  final above = <IgnoreRule>[...ignoreRulesOf(root)];
  var dir = root;
  for (final part in package.substring(root.length).split('/')) {
    if (part.isEmpty) continue;
    dir = '$dir/$part';
    above.addAll(ignoreRulesOf(dir));
  }
  final out = <String>[];
  void walk(String d, List<IgnoreRule> rules) {
    for (final path in children(d)) {
      final name = baseName(path);
      if (name == '.git') continue;
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      final directory = type == FileSystemEntityType.directory;
      if (ignored(rules, path, directory)) continue;
      if (directory) {
        final own = ignoreRulesOf(path);
        walk(path, own.isEmpty ? rules : [...rules, ...own]);
      } else {
        out.add(path.substring(package.length + 1));
      }
    }
  }

  walk(package, above);
  out.sort();
  trackedCache[package] = out;
  return out;
}

// ---------------------------------------------------------------------------
// Matching helpers: Python's bounded `search(text, pos, endpos)` and `match`

String upTo(String text, int? end) =>
    end == null || end >= text.length ? text : text.substring(0, end);

RegExpMatch? search(RegExp re, String text, [int start = 0, int? end]) {
  final bounded = upTo(text, end);
  if (start > bounded.length) return null;
  for (final m in re.allMatches(bounded, start)) {
    return m;
  }
  return null;
}

List<RegExpMatch> findAll(RegExp re, String text, [int start = 0, int? end]) {
  final bounded = upTo(text, end);
  if (start > bounded.length) return <RegExpMatch>[];
  return re.allMatches(bounded, start).toList();
}

RegExpMatch? matchAt(RegExp re, String text, int pos, [int? end]) {
  final bounded = upTo(text, end);
  if (pos > bounded.length) return null;
  return re.matchAsPrefix(bounded, pos) as RegExpMatch?;
}

/// The offset of group [g] of [m]: the groups are found in order in the
/// match, or (with [last]) group [g] is the last occurrence of its text.
int groupStart(RegExpMatch m, int g, {bool last = false}) {
  final whole = m.group(0)!;
  if (last) return m.start + whole.lastIndexOf(m.group(g)!);
  var cursor = 0;
  for (var i = 1; i <= g; i++) {
    final s = m.group(i);
    if (s == null) continue;
    final found = whole.indexOf(s, cursor);
    if (i == g) return m.start + found;
    cursor = found + s.length;
  }
  return -1;
}

/// The edit writing [value] over group [g] of [m].
Edit rewrite(RegExpMatch m, int g, String value, {bool last = false}) {
  final whole = m.group(0)!;
  final head = groupStart(m, g, last: last) - m.start;
  final tail = head + m.group(g)!.length;
  return Edit(
    m.start,
    m.end,
    whole.substring(0, head) + value + whole.substring(tail),
  );
}

/// A grouped figure (`4 337`) as an integer.
int asNumber(String written) =>
    int.parse(written.replaceAll(RegExp(r'\D'), ''));

/// [value] in the grouping style [written] used.
String like(String written, int value) {
  var separator = '';
  for (var i = 0; i < written.length; i++) {
    final ch = written[i];
    if (!RegExp(r'\d').hasMatch(ch)) {
      separator = ch;
      break;
    }
  }
  final digits = '$value';
  if (separator.isEmpty || digits.length <= 3) return digits;
  final head = digits.length % 3 == 0 ? 3 : digits.length % 3;
  final parts = [digits.substring(0, head)];
  for (var i = head; i < digits.length; i += 3) {
    parts.add(digits.substring(i, i + 3));
  }
  return parts.join(separator);
}

int asCount(String written) {
  final word = numberWords[written.trim().toLowerCase()];
  return word ?? asNumber(written);
}

/// [value] the way [written] was written: grouped like it, or spelled out
/// with its capitalisation.
String asWritten(String written, int value) {
  final stripped = written.trim();
  if (numberWords.containsKey(stripped.toLowerCase())) {
    String? word;
    for (final e in numberWords.entries) {
      if (e.value == value) {
        word = e.key;
        break;
      }
    }
    if (word == null) return '$value';
    final upper =
        stripped.isNotEmpty && stripped[0] != stripped[0].toLowerCase();
    return upper ? word[0].toUpperCase() + word.substring(1) : word;
  }
  return like(written, value);
}

/// Python's `str.split()`.
List<String> words(String s) => [
  for (final w in s.split(RegExp(r'\s+')))
    if (w.isNotEmpty) w,
];

String lstripChars(String s, String chars) {
  var i = 0;
  while (i < s.length && chars.contains(s[i])) {
    i++;
  }
  return s.substring(i);
}

/// Python's `splitlines(keepends=True)` for `\n`-ended text.
List<String> linesKeep(String text) {
  final out = <String>[];
  var start = 0;
  while (start < text.length) {
    final nl = text.indexOf('\n', start);
    final end = nl < 0 ? text.length : nl + 1;
    out.add(text.substring(start, end));
    start = end;
  }
  return out;
}

String collapse(String s) =>
    s.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');

bool endsWithAny(String s, List<String> suffixes) {
  for (final x in suffixes) {
    if (s.endsWith(x)) return true;
  }
  return false;
}

// ---------------------------------------------------------------------------
// The report of one document

class Fault {
  Fault(this.kind, this.message, this.offset, this.subject);
  final String kind;
  final String message;
  final int offset;
  final String subject;
}

class Edit {
  Edit(this.start, this.end, this.text);
  final int start;
  final int end;
  final String text;
}

class Report {
  Report(this.name, this.path, this.text);
  final String name;
  final String path;
  final String text;
  final List<Fault> faults = [];
  final List<Edit> edits = [];
  final List<List<int>> read = [];

  void fault(String kind, String message, int offset, [String subject = '']) =>
      faults.add(Fault(kind, message, offset, subject));

  void mark(int start, int end) => read.add([start, end]);

  void markMatch(RegExpMatch m) => read.add([m.start, m.end]);

  bool wasRead(int start, int end) {
    for (final s in read) {
      if (s[0] <= start && end <= s[1]) return true;
    }
    return false;
  }

  bool get clean => faults.isEmpty;

  /// The text with the pending measurements written back, last edit first.
  String repaired() {
    final sorted = List<Edit>.of(edits);
    sorted.sort((a, b) {
      if (a.start != b.start) return b.start.compareTo(a.start);
      if (a.end != b.end) return b.end.compareTo(a.end);
      return b.text.compareTo(a.text);
    });
    var out = text;
    for (final e in sorted) {
      out = out.substring(0, e.start) + e.text + out.substring(e.end);
    }
    return out;
  }
}

// ---------------------------------------------------------------------------
// The audits

Report? audit(String docsRoot, String name) {
  final path = '$docsRoot/$name';
  final text = readText(path);
  final report = Report(name, path, text);
  var measured = false;
  if (auditBarrelExports(text, report)) measured = true;
  if (auditLayoutLines(text, report)) measured = true;
  if (auditPackageInventory(text, report)) measured = true;
  if (auditScreenCounts(text, report)) measured = true;
  if (auditLibrarySize(text, report)) measured = true;
  if (auditIndexSections(docsRoot, text, report)) measured = true;
  if (auditOverviewSections(text, report)) measured = true;

  final moduleMatch = modulePath.firstMatch(text);
  if (moduleMatch != null) {
    final module = at(moduleMatch.group(1)!);
    if (isDir(module)) {
      if (auditModuleHeader(text, module, report)) measured = true;
      if (auditFileInventory(text, module, report)) measured = true;
      if (auditSubfolderMap(text, module, report)) measured = true;
    }
  }

  // Last and unconditionally: what the audits above did not read.
  auditProseLengths(text, report);
  auditProseFileCounts(text, report);
  return measured || report.faults.isNotEmpty ? report : null;
}

class LayoutRow {
  LayoutRow(this.path, this.shown, this.start, this.end);
  final String path;
  final String shown;
  final int start;
  final int end;
}

/// Every layout-block row that names a file, with its span: a file's folder
/// is the chain of folder rows above it at smaller indents.
List<LayoutRow> layoutRows(String text, String package) {
  final rows = <LayoutRow>[];
  for (final fence in layoutFence.allMatches(text)) {
    final body = fence.group(1)!;
    final offset = fence.start + '```text\n'.length;
    var root = '';
    for (final line in body.split('\n')) {
      final w = words(lstripChars(line, branch));
      if (w.isNotEmpty) {
        root = w.first;
        break;
      }
    }
    if (!root.endsWith('/')) continue;
    final indents = <int>[];
    final folders = <String>[];
    var position = offset;
    for (final line in linesKeep(body)) {
      final rest = lstripChars(line, branch);
      final indent = line.length - rest.length;
      final w = words(rest);
      if (w.isNotEmpty && !w.first.startsWith('#')) {
        while (indents.isNotEmpty && indents.last >= indent) {
          indents.removeLast();
          folders.removeLast();
        }
        final hash = w.first.indexOf('#');
        final name = hash < 0 ? w.first : w.first.substring(0, hash);
        if (name.endsWith('/')) {
          indents.add(indent);
          folders.add(name);
        } else if (name.isNotEmpty && !name.endsWith(',')) {
          final shown = normalize(folders.skip(1).join() + name);
          rows.add(
            LayoutRow(
              '$package/$shown',
              shown,
              position,
              position + line.length,
            ),
          );
        }
      }
      position += line.length;
    }
  }
  return rows;
}

/// The package a layout block is rooted at, or null.
String? layoutPackage(String text) {
  final m = packagePath.firstMatch(text);
  if (m == null) return null;
  final package = at(m.group(1)!);
  return isDir(package) ? package : null;
}

bool auditBarrelExports(String text, Report report) {
  final package = layoutPackage(text);
  if (package == null) return false;
  var found = false;
  for (final row in layoutRows(text, package)) {
    final label = search(barrelLabel, text, row.start, row.end);
    if (label == null) {
      final bare = search(bareBarrel, text, row.start, row.end);
      if (bare != null && isFile(row.path)) {
        found = true;
        final actual = exportDirective.allMatches(readText(row.path)).length;
        report.fault(
          'BARREL',
          '`${row.shown}` is called a barrel without a count',
          row.start,
          row.shown,
        );
        report.edits.add(rewrite(bare, 1, 'barrel — $actual exports'));
      }
      continue;
    }
    found = true;
    if (!isFile(row.path)) {
      report.fault(
        'BARREL',
        '`${row.shown}` is not in ${baseName(package)}/',
        row.start,
        row.shown,
      );
      continue;
    }
    final actual = exportDirective.allMatches(readText(row.path)).length;
    final claimed = int.parse(label.group(1)!);
    if (actual != claimed) {
      report.fault(
        'BARREL',
        '`${row.shown}` says $claimed exports, has $actual',
        row.start,
        row.shown,
      );
      report.edits.add(rewrite(label, 1, '$actual'));
    }
  }
  return found;
}

bool auditLayoutLines(String text, Report report) {
  final package = layoutPackage(text);
  if (package == null) return false;
  var found = false;
  for (final row in layoutRows(text, package)) {
    found = true;
    if (!exists(row.path)) {
      report.fault(
        'LAYOUT',
        '`${row.shown}` is not in ${baseName(package)}/',
        row.start,
        row.shown,
      );
      continue;
    }
    final claim = search(layoutLines, text, row.start, row.end);
    if (claim != null) report.markMatch(claim);
    // A rounded figure is a deliberate approximation, not a measurement.
    if (claim == null || claim.group(1) != null || claim.group(3) != null) {
      continue;
    }
    final written = claim.group(2)!;
    final measured = lineCount(row.path);
    if (asNumber(written) != measured) {
      report.fault(
        'LINES',
        '`${row.shown}` says ${written.trim()}, is $measured',
        claim.start,
        row.shown,
      );
      report.edits.add(rewrite(claim, 2, like(written, measured)));
    }
  }
  return found;
}

bool auditModuleHeader(String text, String module, Report report) {
  final pathMatch = modulePath.firstMatch(text);
  if (pathMatch == null) return false;
  final start = text.lastIndexOf('\n\n', pathMatch.start) + 2;
  final blank = text.indexOf('\n\n', pathMatch.start);
  final end = blank < 0 ? text.length : blank;

  final files = search(moduleFilesClaim, text, start, end);
  if (files == null) return false;
  report.markMatch(files);

  final onDisk = moduleFiles(module);
  final dart = [
    for (final p in onDisk)
      if (p.endsWith('.dart')) p,
  ];
  final counted = countedFiles(text, files, end, module);
  final countedList = counted[0] as List<String>;
  final noun = counted[1] as String;

  final written = files.group(1)!;
  if (asCount(written) != countedList.length) {
    report.fault(
      'HEADER',
      'says ${written.trim()} $noun; is ${countedList.length}',
      files.start,
    );
    report.edits.add(rewrite(files, 1, asWritten(written, countedList.length)));
  }

  // The line total always counts the sources.
  final lines = search(moduleLines, text, files.end, end);
  if (lines != null) report.markMatch(lines);
  if (lines != null && lines.group(1) == null) {
    final total = lines.group(2)!;
    var measured = 0;
    for (final p in dart) {
      measured += lineCount(p);
    }
    if (asNumber(total) != measured) {
      report.fault(
        'HEADER',
        'says ${total.trim()} lines; is $measured',
        lines.start,
      );
      report.edits.add(rewrite(lines, 2, like(total, measured)));
    }
  }

  final readme = search(readmeClaim, text, start, end);
  if (readme != null) report.markMatch(readme);
  String? onDiskReadme;
  for (final p in onDisk) {
    if (baseName(p) == 'readme.md') {
      onDiskReadme = p;
      break;
    }
  }
  if (readme != null && onDiskReadme != null) {
    final measured = lineCount(onDiskReadme);
    if (int.parse(readme.group(1)!) != measured) {
      report.fault(
        'HEADER',
        'says readme.md is ${readme.group(1)} lines; is $measured',
        readme.start,
      );
      report.edits.add(rewrite(readme, 1, '$measured'));
    }
  }
  return true;
}

/// A census claim: the match (its group 1 the figure), what it measures and
/// the noun it counts in.
class Claim {
  Claim(this.match, this.measured, this.noun);
  final RegExpMatch match;
  final int measured;
  final String noun;
}

bool auditPackageInventory(String text, Report report) {
  final packageMatch = packagePath.firstMatch(text);
  if (packageMatch == null) return false;
  final package = at(packageMatch.group(1)!);
  if (!isFile('$package/pubspec.yaml')) return false;

  // The paragraph the package path opens, and nothing after it.
  final start = packageMatch.start;
  final blank = text.indexOf('\n\n', start);
  final end = blank < 0 ? text.length : blank;

  final fileClaim = search(pkgFiles, text, start, end);
  final dartClaim = search(pkgDart, text, start, end);
  if (fileClaim == null && dartClaim == null) return false;

  final files = trackedFiles(package);
  if (files == null) return false;
  final dart = [
    for (final f in files)
      if (f.endsWith('.dart')) f,
  ];
  List<String> under(String folder) => [
    for (final f in dart)
      if (f.startsWith('$folder/')) f,
  ];

  final stated = <String>{};
  final claims = packageAtomClaims(
    text,
    start,
    end,
    package,
    files,
    fileClaim,
    report,
    stated,
  );

  // A census states every part of the package that has one.
  for (final folder in ['lib', 'bin', 'test', 'example']) {
    if (under(folder).isNotEmpty && !stated.contains(folder)) {
      report.fault(
        'PKGINV',
        'says nothing about the ${under(folder).length} Dart files under '
            '$folder/',
        start,
        '$folder/',
      );
    }
  }

  final sql = [
    for (final f in files)
      if (f.endsWith('.sql')) f,
  ];
  final assets = [
    for (final f in files)
      if (f.startsWith('assets/')) f,
  ];
  final optional = [
    [pkgSql, sql.length, 'SQL migrations'],
    [pkgAssets, assets.length, 'assets'],
  ];
  for (final o in optional) {
    final match = search(o[0] as RegExp, text, start, end);
    if (match != null) {
      claims.add(Claim(match, o[1] as int, o[2] as String));
    } else if ((o[1] as int) > 0) {
      report.fault(
        'PKGINV',
        'says nothing about the ${o[1]} ${o[2]}',
        start,
        o[2] as String,
      );
    }
  }

  for (final claim in claims) {
    final written = claim.match.group(1)!;
    if (asNumber(written) == claim.measured) continue;
    report.fault(
      'PKGINV',
      'says ${written.trim()} ${claim.noun}; is ${claim.measured}',
      claim.match.start,
      claim.noun,
    );
    report.edits.add(rewrite(claim.match, 1, like(written, claim.measured)));
  }
  return true;
}

/// Every package-atom figure in `text[start:end]`, with what it measures;
/// the folders an `N under` atom named are added to [stated]. Shared by the
/// census audit and the index audit.
List<Claim> packageAtomClaims(
  String text,
  int start,
  int end,
  String package,
  List<String> files,
  RegExpMatch? fileClaim,
  Report report,
  Set<String> stated,
) {
  final dart = [
    for (final f in files)
      if (f.endsWith('.dart')) f,
  ];
  List<String> under(String folder) => [
    for (final f in dart)
      if (f.startsWith('$folder/')) f,
  ];
  List<String> handwritten(List<String> paths) => [
    for (final p in paths)
      if (!endsWithAny(p, generatedDart)) p,
  ];

  final claims = <Claim>[];
  if (fileClaim != null) claims.add(Claim(fileClaim, files.length, 'files'));
  final dartClaim = search(pkgDart, text, start, end);
  if (dartClaim != null)
    claims.add(Claim(dartClaim, dart.length, 'Dart files'));
  for (final match in findAll(pkgUnder, text, start, end)) {
    final folder = match.group(2)!;
    stated.add(folder);
    claims.add(Claim(match, under(folder).length, 'Dart files under $folder/'));
  }

  for (final segment in findAll(pkgSegment, text, start, end)) {
    final folder = segment.group(1)!;
    final hand = handwritten(under(folder));
    final tail = segment.end - 1;
    final body = tail - segment.group(2)!.length;
    for (final match in findAll(pkgLines, text, body, tail)) {
      report.markMatch(match);
      var total = 0;
      for (final p in hand) {
        total += lineCount('$package/$p');
      }
      claims.add(Claim(match, total, 'hand-written lines under $folder/'));
    }
    for (final match in findAll(pkgHand, text, body, tail)) {
      claims.add(
        Claim(match, hand.length, 'hand-written files under $folder/'),
      );
    }
  }
  for (final claim in claims) {
    report.markMatch(claim.match);
  }
  return claims;
}

bool auditLibrarySize(String text, Report report) {
  final package = layoutPackage(text);
  if (package == null) return false;
  final total = libTotal.firstMatch(text);
  if (total == null) return false;

  final blank = text.indexOf('\n\n', total.start);
  final end = blank < 0 ? text.length : blank;

  final tracked = trackedFiles(package);
  if (tracked == null) return false;
  final sources = [
    for (final f in tracked)
      if (f.startsWith('lib/') &&
          f.endsWith('.dart') &&
          !endsWithAny(f, generatedDart))
        f,
  ];
  var measured = 0;
  for (final f in sources) {
    measured += lineCount('$package/$f');
  }
  report.markMatch(total);
  final written = total.group(1)!;
  if (asNumber(written) != measured) {
    report.fault(
      'LIBSIZE',
      'says lib/ totals ${written.trim()} lines; is $measured',
      total.start,
    );
    report.edits.add(rewrite(total, 1, like(written, measured)));
  }

  final count = search(libFiles, text, total.end, end);
  if (count != null) report.markMatch(count);
  if (count != null && asCount(count.group(1)!) != sources.length) {
    report.fault(
      'LIBSIZE',
      'says lib/ is ${count.group(1)!.trim()} files; is ${sources.length}',
      count.start,
    );
    report.edits.add(
      rewrite(count, 1, asWritten(count.group(1)!, sources.length)),
    );
  }

  final byName = <String, String>{};
  for (final f in sources) {
    byName[baseName(f)] = f;
  }
  for (final claim in findAll(libFile, text, total.end, end)) {
    report.markMatch(claim);
    final name = claim.group(1)!;
    final source = byName[name];
    if (source == null) {
      report.fault('LIBSIZE', '`$name` is not under lib/', claim.start, name);
      continue;
    }
    final length = lineCount('$package/$source');
    if (asNumber(claim.group(2)!) != length) {
      report.fault(
        'LIBSIZE',
        '`$name` says ${claim.group(2)!.trim()}; is $length',
        claim.start,
        name,
      );
      report.edits.add(rewrite(claim, 2, like(claim.group(2)!, length)));
    }
  }
  return true;
}

/// The rows of the table whose header line [header] matches, by their first
/// cell, each matched with [row] at its line's offset.
Map<String, RegExpMatch> tableRows(String text, RegExp header, RegExp row) {
  final rows = <String, RegExpMatch>{};
  var inTable = false;
  var position = 0;
  for (final line in linesKeep(text)) {
    if (header.matchAsPrefix(line) != null) {
      inTable = true;
    } else if (inTable && !line.startsWith('|')) {
      inTable = false;
    } else if (inTable) {
      final m = row.matchAsPrefix(text, position) as RegExpMatch?;
      if (m != null) rows[m.group(1)!] = m;
    }
    position += line.length;
  }
  return rows;
}

bool auditSubfolderMap(String text, String module, Report report) {
  final rows = tableRows(text, mapHeader, mapRow);
  if (rows.isEmpty) return false;

  final names = rows.keys.toList()..sort();
  for (final name in names) {
    final match = rows[name]!;
    final folder = '$module/$name';
    if (!isDir(folder)) {
      report.fault(
        'COUNT',
        '`$name/` is not in ${baseName(module)}/',
        match.start,
        '$name/',
      );
      continue;
    }
    final actual = declaredTypes(folder).length;
    final claimed = int.parse(match.group(2)!);
    if (actual != claimed) {
      report.fault(
        'COUNT',
        '`$name/` says $claimed types, has $actual',
        match.start,
        '$name/',
      );
      report.edits.add(rewrite(match, 2, '$actual', last: true));
    }
  }

  for (final folder in children(module)) {
    if (!isDir(folder)) continue;
    final name = baseName(folder);
    if (!rows.containsKey(name)) {
      report.fault(
        'COUNT',
        '`$name/` is on disk, not in the map',
        rows.values.first.start,
        '$name/',
      );
    }
  }
  return true;
}

bool auditFileInventory(String text, String module, Report report) {
  final rows = tableRows(text, tableHeader, tableRow);
  if (rows.isEmpty) return false;

  final onDisk = <String, String>{};
  for (final p in children(module)) {
    if (isFile(p)) onDisk[baseName(p)] = p;
  }

  final names = rows.keys.toList()..sort();
  for (final name in names) {
    final match = rows[name]!;
    final actual = onDisk[name];
    if (actual == null) {
      report.fault(
        'UNKNOWN',
        '`$name` is not in ${baseName(module)}/',
        match.start,
        name,
      );
      continue;
    }
    final measured = lineCount(actual);
    final claimed = int.parse(match.group(2)!);
    if (measured != claimed) {
      report.fault(
        'LINES',
        '`$name` says $claimed, is $measured',
        match.start,
        name,
      );
      report.edits.add(rewrite(match, 2, '$measured'));
    }
  }

  for (final name in onDisk.keys) {
    if (!rows.containsKey(name)) {
      report.fault(
        'ABSENT',
        '`$name` is on disk, not in the table',
        rows.values.first.start,
        name,
      );
    }
  }
  return true;
}

/// [text] with fenced blocks and table rows blanked, offsets preserved.
String proseText(String text) {
  final keep = StringBuffer();
  var fenced = false;
  for (final line in linesKeep(text)) {
    final stripped = line.trimLeft();
    if (stripped.startsWith('```')) {
      fenced = !fenced;
      keep.write(' ' * line.length);
    } else if (fenced || stripped.startsWith('|')) {
      keep.write(' ' * line.length);
    } else {
      keep.write(line);
    }
  }
  return keep.toString();
}

void auditProseLengths(String text, Report report) {
  final prose = proseText(text);
  for (final match in proseLength.allMatches(prose)) {
    if (proseExempt.matchAsPrefix(prose, match.start) != null) continue;
    if (report.wasRead(match.start, match.end)) continue;
    final quoted = text.substring(match.start, match.end).trim();
    final line = countOf(text, '\n', 0, match.start) + 1;
    report.fault(
      'PROSE',
      'line $line: `$quoted` is a length no gate can check; '
          'state it in the inventory or drop the number',
      match.start,
      quoted,
    );
  }
}

void auditProseFileCounts(String text, Report report) {
  final prose = proseText(text);
  for (final match in proseFiles.allMatches(prose)) {
    if (report.wasRead(match.start, match.end)) continue;
    final quoted = collapse(text.substring(match.start, match.end));
    final line = countOf(text, '\n', 0, match.start) + 1;
    report.fault(
      'PROSE',
      'line $line: `$quoted` is a file count no gate can check; '
          'state it in the census or drop the number',
      match.start,
      quoted,
    );
  }
}

/// The module a document's census measures, or null when it measures a
/// package (its package path comes first) or none.
String? censusModule(String text) {
  final module = modulePath.firstMatch(text);
  if (module == null) return null;
  final package = packagePath.firstMatch(text);
  if (package != null && package.start < module.start) return null;
  final path = at(module.group(1)!);
  return isDir(path) ? path : null;
}

/// The files a `N files` claim counts and the noun it counts them in:
/// `source files` / `Dart files` leave the readme out, a bare `files` counts
/// it only when a breakdown naming it follows.
List<Object> countedFiles(
  String text,
  RegExpMatch files,
  int end,
  String module,
) {
  final onDisk = moduleFiles(module);
  final dart = [
    for (final p in onDisk)
      if (p.endsWith('.dart')) p,
  ];
  if ((files.group(2) ?? '').trim().isNotEmpty) return [dart, 'source files'];
  if (matchAt(breakdownReadme, text, files.end, end) != null) {
    return [onDisk, 'files'];
  }
  return [dart, 'source files'];
}

bool auditIndexSections(String docsRoot, String text, Report report) {
  final sections = indexSection.allMatches(text).toList();
  if (sections.isEmpty) return false;

  for (final section in sections) {
    final doc = section.group(1)!;
    final linked = '$docsRoot/$doc';
    if (!isFile(linked)) {
      report.fault('INDEX', '`$doc` is not a document', section.start, doc);
      continue;
    }
    final linkedText = readText(linked);
    final module = censusModule(linkedText);
    final end = section.end;
    final start = end - section.group(2)!.length;
    if (module == null) {
      auditIndexPackage(text, doc, start, end, linkedText, report);
      continue;
    }

    final files = search(indexFiles, text, start, end);
    if (files != null) report.markMatch(files);
    final lines = search(indexLines, text, start, end);
    if (lines != null) report.markMatch(lines);

    if (files != null) {
      final counted = countedFiles(text, files, end, module);
      var measured = (counted[0] as List<String>).length;
      var noun = counted[1] as String;
      if (matchAt(besidesBarrel, text, files.end, end) != null) {
        measured -= 1;
        noun = '$noun besides the barrel';
      }
      if (asCount(files.group(1)!) != measured) {
        report.fault(
          'INDEX',
          '`$doc` says ${files.group(1)!.trim()} $noun; is $measured',
          files.start,
          doc,
        );
        report.edits.add(
          rewrite(files, 1, asWritten(files.group(1)!, measured)),
        );
      }
    }

    // Only an exact figure: an approximation was read and waived.
    if (lines != null && lines.group(1) == null && lines.group(3) == null) {
      final group = lines.group(2) != null ? 2 : 4;
      var measured = 0;
      for (final p in moduleFiles(module)) {
        if (p.endsWith('.dart')) measured += lineCount(p);
      }
      final written = lines.group(group)!;
      if (asNumber(written) != measured) {
        report.fault(
          'INDEX',
          '`$doc` says ${written.trim()} lines; is $measured',
          lines.start,
          doc,
        );
        report.edits.add(rewrite(lines, group, like(written, measured)));
      }
    }
  }
  return true;
}

/// A package index entry's figures against the package, read with the
/// census's own atoms; a file count in any other shape is reported.
void auditIndexPackage(
  String text,
  String doc,
  int start,
  int end,
  String linkedText,
  Report report,
) {
  final packageMatch = packagePath.firstMatch(linkedText);
  if (packageMatch == null) return;
  final package = at(packageMatch.group(1)!);
  if (!isFile('$package/pubspec.yaml')) return;
  final files = trackedFiles(package);
  if (files == null) return;

  final fileClaim = search(indexPkgFiles, text, start, end);
  final claims = packageAtomClaims(
    text,
    start,
    end,
    package,
    files,
    fileClaim,
    report,
    <String>{},
  );
  for (final claim in claims) {
    final written = claim.match.group(1)!;
    if (asNumber(written) == claim.measured) continue;
    report.fault(
      'INDEX',
      '`$doc` says ${written.trim()} ${claim.noun}; is ${claim.measured}',
      claim.match.start,
      doc,
    );
    report.edits.add(rewrite(claim.match, 1, like(written, claim.measured)));
  }

  for (final match in findAll(indexFiles, text, start, end)) {
    var read = false;
    for (final claim in claims) {
      if (claim.match.start <= match.start && match.start < claim.match.end) {
        read = true;
      }
    }
    if (read) continue;
    report.fault(
      'INDEX',
      '`$doc` states `${collapse(match.group(0)!)}`, a file count no census '
          'atom reads; write it as the census does or drop it',
      match.start,
      doc,
    );
  }
}

bool auditOverviewSections(String text, Report report) {
  final tallies = overviewTally.allMatches(text).toList();
  final modules = overviewModule.allMatches(text).toList();
  if (tallies.isEmpty && modules.isEmpty) return false;

  final boundaries = [
    for (final m in overviewBoundary.allMatches(text)) m.start,
  ];
  for (final tally in tallies) {
    var end = text.length;
    for (final b in boundaries) {
      if (b > tally.start) {
        end = b;
        break;
      }
    }
    var measured = 0;
    for (final m in modules) {
      if (tally.end < m.start && m.start < end) measured++;
    }
    final nl = text.indexOf('\n', tally.start);
    final heading = text
        .substring(tally.start, nl < 0 ? text.length : nl)
        .trim();
    if (int.parse(tally.group(1)!) != measured) {
      report.fault(
        'OVERVIEW',
        '$heading states ${tally.group(1)}; has $measured',
        tally.start,
        heading,
      );
      report.edits.add(rewrite(tally, 1, '$measured', last: true));
    }
  }
  return true;
}

/// The package a census names, or null.
String? censusPackage(String text) {
  final m = packagePath.firstMatch(text);
  if (m == null) return null;
  final package = at(m.group(1)!);
  return isFile('$package/pubspec.yaml') ? package : null;
}

/// The demo application named closest above [before], or null.
String? nearestScreenPackage(String text, int before) {
  var bestAt = -1;
  String? bestName;
  for (final name in screenSources.keys) {
    final found = text.lastIndexOf(name, before - name.length < 0 ? 0 : before);
    final hit = found != -1 && found + name.length <= before ? found : -1;
    if (hit != -1 && (bestName == null || hit > bestAt)) {
      bestAt = hit;
      bestName = name;
    }
  }
  if (bestName == null) return null;
  final package = at(bestName);
  return isFile('$package/pubspec.yaml') ? package : null;
}

bool auditScreenCounts(String text, Report report) {
  final subject = layoutPackage(text) ?? censusPackage(text);
  var measured = false;
  for (final match in screenCount.allMatches(text)) {
    String? package =
        subject != null && screenSources.containsKey(baseName(subject))
        ? subject
        : null;
    package ??= nearestScreenPackage(text, match.start);
    if (package == null) continue;
    final name = baseName(package);
    final rule = screenSources[name]!;
    final file = rule[0] as String;
    measured = true;
    final listing = '$package/$file';
    if (!isFile(listing)) {
      report.fault(
        'SCREENS',
        '$name states a screen count but $file is gone, so nothing counts it',
        match.start,
        name,
      );
      continue;
    }
    final actual = (rule[1] as RegExp).allMatches(readText(listing)).length;
    final claimed = asNumber(match.group(1)!);
    if (claimed != actual) {
      report.fault(
        'SCREENS',
        'says $claimed demo screens; $name/$file declares $actual',
        match.start,
        name,
      );
    }
  }
  return measured;
}

// ---------------------------------------------------------------------------
// The run

/// The completion documents' names, sorted; null when the folder is missing.
List<String>? documentsIn(String docsRoot) {
  if (!isDir(docsRoot)) return null;
  final names = <String>[];
  for (final path in children(docsRoot)) {
    final name = baseName(path);
    if (name.endsWith('.md') && isFile(path)) names.add(name);
  }
  names.sort();
  return names;
}

List<Report> auditAll(String docsRoot, List<String> documents) {
  final reports = <Report>[];
  for (final name in documents) {
    final report = audit(docsRoot, name);
    if (report != null) reports.add(report);
  }
  return reports;
}

int lineAt(String text, int offset) =>
    offset < 0 ? 1 : countOf(text, '\n', 0, offset) + 1;

void check(CheckContext c) {
  final completion =
      (c.parameters['completion'] as String?) ?? defaultCompletion;
  setUp(c.folder);
  final docsRoot = normalize('$coreRoot/$completion');
  final documents = documentsIn(docsRoot);
  if (documents == null) {
    c.finding(
      '$code.not-measured',
      'the completion documents are not at $completion: nothing measured',
    );
    return;
  }
  final reports = auditAll(docsRoot, documents);
  // A checker that quietly stops finding measurements reports a clean tree.
  if (reports.isEmpty) {
    c.finding(
      '$code.not-measured',
      'no measurements found in the ${documents.length} documents under '
          '$completion: nothing measured',
      file: completion,
    );
    return;
  }
  for (final report in reports) {
    for (final f in report.faults) {
      c.finding(
        '$code.${f.kind.toLowerCase()}',
        f.message,
        file: '$completion/${report.name}',
        line: lineAt(report.text, f.offset),
        evidence: f.subject.isEmpty ? null : f.subject,
      );
    }
  }
}

/// The repair, run with `buildkit :dcli tool/checks/completion_inventories.dart`
/// in tom_ai/core: every measurement the rule can re-take is written back
/// into its completion document; nothing else is written.
void main(List<String> args) {
  final core = Directory.current.path;
  if (!isFile('$core/tool/checks/completion_inventories.dart')) {
    print('run it in tom_ai/core: $core is not tom_core');
    return;
  }
  setUp(core);
  final docsRoot = normalize('$coreRoot/$defaultCompletion');
  final documents = documentsIn(docsRoot);
  if (documents == null) {
    print('completion documents not found at $docsRoot');
    return;
  }
  final reports = auditAll(docsRoot, documents);
  if (reports.isEmpty) {
    print('no measurements found under $docsRoot');
    return;
  }
  var total = 0;
  var rewritten = 0;
  var defective = 0;
  for (final report in reports) {
    if (report.clean) continue;
    defective++;
    total += report.faults.length;
    rewritten += report.edits.length;
    print(report.name);
    for (final f in report.faults) {
      print('    ${f.kind.padRight(8)} ${f.message}');
    }
    if (report.edits.isNotEmpty) {
      File(report.path).writeAsStringSync(report.repaired());
    }
  }
  print('');
  print(
    '${reports.length} documents audited, $defective defective, '
    '$total faults',
  );
  print('rewrote $rewritten; ${total - rewritten} need a hand');
}
